import Combine
import Foundation
import UIKit

enum VoiceMicrophoneAccess: Sendable { case granted, undetermined, denied }

/// The microphone as the view model sees it. `VoiceActivityDetector` is the real one.
@MainActor
protocol VoiceCaptureEngine: AnyObject {
    var delegate: (any VoiceActivityDelegate)? { get set }
    var conversationalCapture: Bool { get set }
    var maxSegmentSeconds: Double { get set }
    var isRunning: Bool { get }
    var isSpeaking: Bool { get }
    var runningDuration: TimeInterval { get }
    func start() throws
    func stop()
    func flush()
    @discardableResult func flushRawFallback() -> Bool
}

extension VoiceActivityDetector: VoiceCaptureEngine {}

/// Everything the view model reaches outside itself, so its timing and races can be driven by tests.
struct VoiceInputDependencies {
    var makeEngine: @MainActor () -> any VoiceCaptureEngine
    var microphoneAccess: @MainActor () -> VoiceMicrophoneAccess
    var requestMicrophone: @MainActor () async -> Bool
    var requestSpeech: @MainActor () async -> Bool
    var ensureProviderGroups: @MainActor () -> Void
    var candidates: @MainActor (_ loadBalanceSeed: Int) -> [VoiceRecognizerRoute]
    var systemRoute: @MainActor () -> VoiceRecognizerRoute
    var onDevicePreference: @MainActor () -> Bool?
    var prewarmSystemRecognizer: @MainActor (_ language: String) -> Void
    var stopReplyAudio: @MainActor () -> Void
    var startCaptions: @MainActor (_ language: String, _ onEvent: @escaping @MainActor @Sendable (VoiceCaptionEvent) -> Void) -> (any VoiceCaptionSession)?
    var sleep: @Sendable (TimeInterval) async throws -> Void
    var showFailure: @MainActor (VoiceInputFailure) -> Void
    var recordEdit: @MainActor (_ before: String, _ after: String, _ locale: String) -> Void
    /// Sets the capture flag reply speech watches.
    var setCapturing: @MainActor (Bool) -> Void

    @MainActor static var live: VoiceInputDependencies {
        VoiceInputDependencies(
            makeEngine: { VoiceActivityDetector() },
            microphoneAccess: {
                let permission = VoiceActivityDetector.microphonePermission
                if permission == .granted { return .granted }
                return permission == .undetermined ? .undetermined : .denied
            },
            requestMicrophone: { await VoiceActivityDetector.requestMicrophonePermission() },
            requestSpeech: { await SystemVoiceProvider.ensureSpeechAuthorization() },
            ensureProviderGroups: {
                ProviderConfigStore.shared.ensureDefaultVoiceInputGroup()
                ProviderConfigStore.shared.ensureDefaultVoiceOutputGroup()
            },
            candidates: VoiceRecognitionRoutes.candidates(loadBalanceSeed:),
            systemRoute: VoiceRecognitionRoutes.system,
            onDevicePreference: VoiceRecognitionRoutes.onDevicePreference,
            prewarmSystemRecognizer: { SystemVoiceProvider.shared.prewarm(language: $0) },
            stopReplyAudio: { VoiceOutputPlayer.shared.stopAll() },
            startCaptions: { VoiceLiveCaptions.start(language: $0, onEvent: $1) },
            sleep: { try await Task.sleep(for: .seconds($0)) },
            showFailure: { SenkoToast.show($0.message, duration: 2.2, systemImage: $0.systemImage) },
            recordEdit: { before, after, locale in
                Task.detached(priority: .utility) {
                    await VoiceCorrectionRecorder.shared.recordEdit(before: before, after: after, locale: locale)
                }
            },
            setCapturing: { VoiceModePreference.shared.isCapturing = $0 }
        )
    }
}

/// Dictation state shared by the chat and Office panels and the voice workspace.
///
/// Three rules hold the races down:
/// - Every path that ends a capture goes through `closeCapture()`, which invalidates a start still waiting on a
///   permission and a finish still waiting for its flushed segment.
/// - A transcription attempt is live only while it is in `attempts`. Cancelling removes it, so whatever it returns
///   later touches nothing.
/// - Audio kept for a retry is held by the view model, not by an attempt, and only `reset` and `clearAndRearm`
///   forget it. A conversation pause leaves it, so those words still land.
@MainActor
final class VoiceInputViewModel: ObservableObject {
    enum State: Equatable { case waiting, recording, result }

    /// Why a capture ended with nothing on its way to the transcript.
    enum NoUtteranceReason: Equatable, Sendable {
        /// The segment was under the length gate.
        case discarded
        /// The recognizer heard no words, or there was no audio to send.
        case noSpeech
        /// Nobody spoke before the idle timer ran out.
        case idle
    }

    /// Things a host must hear about every time, even when the same thing happens twice in a row, which a
    /// published value can't promise.
    enum CaptureEvent: Equatable, Sendable {
        case endedWithoutUtterance(NoUtteranceReason)
        /// The microphone is off in Settings, or the host disallowed capture.
        case startRefused
        case startFailed
        case interrupted
        case transcriptionFailed
        /// Words were heard, and `acceptsWords` said they are not for the transcript.
        case wordsRefused
    }

    /// Waits for what is being transcribed, then does this.
    enum AfterTranscription: Equatable { case listen, edit }

    /// Pinned by the characterization tests as `startError` after an interruption.
    static var interruptedMessage: String { AppLocalized("Recording was interrupted — tap the mic to resume") }

    static let levelCount = 20
    private static let systemSegmentCap: TimeInterval = 59
    private static let cloudSegmentCap: TimeInterval = 300
    private static let minimumUtterance: TimeInterval = 2
    private static let minimumConversationalUtterance: TimeInterval = 0.2
    private static let quietDiscard: TimeInterval = 0.3
    private static let forceFlushDelay: TimeInterval = 5
    /// How long a finish waits for the engine's flushed segment, which arrives on a later main-queue turn.
    static let finalSegmentGrace: TimeInterval = 0.5
    private static let backgroundGrace: TimeInterval = 15
    private static let retryCountdownSeconds = 5

    @Published var state: State = .waiting {
        didSet { if oldValue == .recording, state != .recording { stopCaptions(clearing: false) } }
    }
    @Published var transcript = ""
    @Published private(set) var liveTranscript = ""
    @Published private(set) var waveformLevels = [Float](repeating: 0.1, count: VoiceInputViewModel.levelCount)
    @Published private(set) var isEditingTranscript = false
    @Published var permissionDenied = false
    @Published var startError: String?
    @Published private(set) var transcribeError: String?
    @Published private(set) var retryCountdown: Int?
    @Published private(set) var canManualRetry = false
    @Published private(set) var lastFailure: VoiceInputFailure?
    @Published private(set) var isTranscribing = false
    @Published private(set) var finalUtteranceToken = 0
    @Published private(set) var collapseAfterSendToken = 0
    @Published private(set) var afterTranscription: AfterTranscription?
    @Published var language = VoiceLanguages.lastUsed {
        didSet { if language != oldValue { VoiceLanguages.lastUsed = language } }
    }

    /// Hosts set this; the transcript appends either way.
    var accumulate = false
    var conversationalCapture = false { didSet { engine.conversationalCapture = conversationalCapture } }
    var recordingSessionLimit: TimeInterval = 300
    var idlePauseInterval: TimeInterval = 30
    var keepsRecordingInBackground = false
    var captureAllowed: (() -> Bool)?
    var onListeningSamples: ((Data, Double) -> Void)?
    var onTranscript: ((String) -> Void)?
    /// Asked before recognized words are written; when false they are dropped and the transcript is not touched.
    var acceptsWords: (() -> Bool)?
    /// The words written last, until the transcript is cleared or they are taken back.
    private var lastWords: String?

    /// Sent after the state it describes is in place, so a subscriber may read the view model and act at once.
    let captureEvents = PassthroughSubject<CaptureEvent, Never>()

    /// `startError` holds the interruption notice, which is not a failed start.
    var startErrorIsInterruption: Bool { startError == Self.interruptedMessage }

    /// A system permission prompt is up for a start in progress. The prompt makes the scene inactive; that is not
    /// the person leaving.
    private(set) var isRequestingPermission = false

    private struct KeptAudio {
        var data: Data
        var language: String
    }

    private enum AttemptKind { case handOff, automaticRetry, manualRetry }

    private let dependencies: VoiceInputDependencies
    private let engine: any VoiceCaptureEngine
    private var observers: Set<AnyCancellable> = []

    private var routes: [VoiceRecognizerRoute] = []
    private var stickyRouteId: String?
    private var loadBalanceSeed = 0

    private var pendingSegments: [Data] = []
    private var keptAudio: KeptAudio?
    private var attempts: [Int: Task<Void, Never>] = [:]
    private var nextAttemptId = 0

    /// Bumped by `closeCapture()`. Work that crossed a suspension compares it to learn the capture it served is over.
    private var captureEpoch = 0
    private var startTask: Task<Void, Never>?
    private var finishingEpoch: Int?
    /// A finish flushed the engine and its last segment hasn't arrived. That segment skips the length gate.
    private var awaitingFinalSegment = false
    private var finalSegmentTimer: Task<Void, Never>?
    /// Set once this view model has asked for the capture flag, so another panel's capture is never switched off.
    private var holdsCaptureFlag = false
    /// Stopped: a speech start still hopping to the main actor must not read as recording.
    private var captureClosed = false
    /// Reset or sent: a segment still hopping to the main actor belongs to text that is gone.
    private var discardsLateSegments = false

    private var idleTimer: Task<Void, Never>?
    private var sessionTimer: Task<Void, Never>?
    private var backgroundTimer: Task<Void, Never>?
    private var forceFlushTimer: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?

    private var captions: (any VoiceCaptionSession)?
    private var captionsUnavailable = false

    private var editSnapshot: String?
    private var panelOwner: UUID?
    #if DEBUG
    private var lastSegmentEnd: String?
    #endif

    convenience init() { self.init(dependencies: .live) }

    init(dependencies: VoiceInputDependencies) {
        self.dependencies = dependencies
        engine = dependencies.makeEngine()
        engine.delegate = self
        let center = NotificationCenter.default
        center.publisher(for: UIScene.didActivateNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.refreshMicrophoneAccess() } }.store(in: &observers)
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.enteredBackground() } }.store(in: &observers)
        center.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.returnedToForeground() } }.store(in: &observers)
    }

    isolated deinit {
        for timer in [idleTimer, sessionTimer, backgroundTimer, forceFlushTimer, countdownTask, startTask, finalSegmentTimer] {
            timer?.cancel()
        }
        attempts.values.forEach { $0.cancel() }
        captions?.stop()
        if engine.isRunning { engine.stop() }
        releaseCaptureFlag()
    }

    // MARK: Hosts

    func prepare() {
        dependencies.ensureProviderGroups()
        loadBalanceSeed = Int.random(in: 0 ... Int(Int32.max))
        refreshInputProvider()
        permissionDenied = dependencies.microphoneAccess() == .denied
        if !engine.isRunning, !isEditingTranscript { state = .waiting }
        if activeRouteIsSystem { dependencies.prewarmSystemRecognizer(language) }
    }

    func refreshInputProvider() {
        routes = dependencies.candidates(loadBalanceSeed)
        if let stickyRouteId, !routes.contains(where: { $0.id == stickyRouteId }) { self.stickyRouteId = nil }
    }

    /// Settings can grant the microphone while the app is away; the capture button must follow without leaving voice mode.
    func refreshMicrophoneAccess() {
        let denied = dependencies.microphoneAccess() == .denied
        if permissionDenied != denied { permissionDenied = denied }
    }

    /// A panel took over this view model. The view model outlives a panel, so audio from the one before
    /// must not reach the composer now on screen. SwiftUI may run either panel's lifecycle first.
    func panelAppeared(_ panel: UUID) {
        if let panelOwner, panelOwner != panel { reset(clearTranscript: false) }
        panelOwner = panel
    }

    /// Returns false when another panel already took over, and the leaving panel must leave capture alone.
    @discardableResult
    func panelDisappeared(_ panel: UUID) -> Bool {
        guard panelOwner == panel else { return false }
        panelOwner = nil
        return true
    }

    func ownsPanel(_ panel: UUID) -> Bool { panelOwner == panel }

    // MARK: Main button

    func handleMainButtonTap() {
        if engine.isRunning {
            finishCapture(allowRawFallback: true)
            return
        }
        if isEditingTranscript { endEditing(resume: false) }
        guard startTask == nil else { return }
        let access = dependencies.microphoneAccess()
        if access == .denied {
            microphoneRefused()
            return
        }
        let epoch = captureEpoch
        isRequestingPermission = true
        startTask = Task { [weak self] in
            guard let self else { return }
            if access == .undetermined {
                let granted = await dependencies.requestMicrophone()
                guard epoch == captureEpoch else { return }
                guard granted else {
                    finishStartRequest()
                    microphoneRefused()
                    return
                }
            }
            let speechAllowed = await dependencies.requestSpeech()
            guard epoch == captureEpoch else { return }
            finishStartRequest()
            if activeRouteIsSystem {
                if !speechAllowed { report(.speechPermissionDenied) }
                dependencies.prewarmSystemRecognizer(language)
            }
            startCapture()
        }
    }

    private func finishStartRequest() {
        startTask = nil
        isRequestingPermission = false
    }

    private func microphoneRefused() {
        permissionDenied = true
        report(.micPermissionDenied)
        captureEvents.send(.startRefused)
    }

    private func startCapture() {
        if let captureAllowed, !captureAllowed() {
            captureEvents.send(.startRefused)
            return
        }
        stopWaitingForFinalSegment()
        afterTranscription = nil
        stopCaptions(clearing: true)
        captionsUnavailable = false
        dependencies.stopReplyAudio()
        claimCaptureFlag()
        engine.conversationalCapture = conversationalCapture
        engine.maxSegmentSeconds = activeRouteIsSystem ? Self.systemSegmentCap : Self.cloudSegmentCap
        captureClosed = false
        discardsLateSegments = false
        do {
            try engine.start()
        } catch {
            // A start that failed part-way may hold the audio session and the keep-alive suspension.
            engine.stop()
            releaseCaptureFlag()
            captureClosed = true
            let detail = error.localizedDescription
            startError = detail
            state = .waiting
            report(.startFailed(detail))
            captureEvents.send(.startFailed)
            return
        }
        state = .recording
        startError = nil
        transcribeError = nil
        lastFailure = nil
        scheduleIdleTimer()
        sessionTimer?.cancel()
        sessionTimer = timer(after: recordingSessionLimit) { [weak self] in self?.finishCapture(allowRawFallback: false) }
    }

    /// Stops the mic and keeps what was said. Everything pending goes to the recognizer whatever its length. The
    /// engine hands over its flushed segment on a later main-queue turn, possibly after the mic is off; until it
    /// arrives, or `finalSegmentGrace` passes, that segment skips the length gate too.
    private func finishCapture(allowRawFallback: Bool) {
        guard finishingEpoch != captureEpoch else { return }
        finishingEpoch = captureEpoch
        let epoch = captureEpoch
        let hadSpeech = engine.isSpeaking
        let ranFor = engine.runningDuration
        awaitingFinalSegment = true
        finalSegmentTimer?.cancel()
        finalSegmentTimer = timer(after: Self.finalSegmentGrace) { [weak self] in
            guard let self else { return }
            finalSegmentTimer = nil
            awaitingFinalSegment = false
            flushPending()
            runAfterTranscriptionIfSettled()
        }
        engine.flush()
        if allowRawFallback, !hadSpeech, ranFor > 1 { engine.flushRawFallback() }
        Task { [weak self] in
            guard let self, epoch == captureEpoch else { return }
            flushPending()
            closeCapture(keepingCaption: !attempts.isEmpty)
            if !isEditingTranscript { state = .waiting }
            runAfterTranscriptionIfSettled()
        }
    }

    /// Plain dictation's pause: stop the mic but keep every word, including what is still being transcribed.
    func finishListening() {
        if engine.isRunning { finishCapture(allowRawFallback: true) }
    }

    /// Finishes any capture, then does `action` once the words on their way have landed (or failed).
    func run(afterTranscription action: AfterTranscription) {
        afterTranscription = action
        finishListening()
        runAfterTranscriptionIfSettled()
    }

    /// The person moved on (settings, leaving the scene, a stop): forget what was waiting for the words, but let
    /// the words themselves land.
    func dropQueuedAction() {
        afterTranscription = nil
    }

    private func runAfterTranscriptionIfSettled() {
        guard let action = afterTranscription, attempts.isEmpty, !awaitingFinalSegment, !engine.isRunning,
              startTask == nil else { return }
        afterTranscription = nil
        switch action {
        case .listen: handleMainButtonTap()
        case .edit: beginEditing()
        }
    }

    private func stopWaitingForFinalSegment() {
        awaitingFinalSegment = false
        finalSegmentTimer?.cancel()
        finalSegmentTimer = nil
    }

    func stopListening() {
        dropQueuedAction()
        closeCapture()
        if !isEditingTranscript { state = .waiting }
    }

    /// The one way a capture ends: mic off, timers off, flag released, any start in progress abandoned. The caption
    /// stays only while a recognizer is working on those words; every outcome clears it then.
    private func closeCapture(keepingCaption: Bool = false) {
        captureEpoch += 1
        startTask?.cancel()
        startTask = nil
        isRequestingPermission = false
        captureClosed = true
        stopCaptions(clearing: !keepingCaption)
        if engine.isRunning { engine.stop() }
        cancelCaptureTimers()
        releaseCaptureFlag()
    }

    private func claimCaptureFlag() {
        holdsCaptureFlag = true
        dependencies.setCapturing(true)
    }

    private func releaseCaptureFlag() {
        guard holdsCaptureFlag else { return }
        holdsCaptureFlag = false
        dependencies.setCapturing(false)
    }

    // MARK: After a send or leaving

    /// The composer was sent: nothing from before the send may reach it again.
    func clearAndRearm() {
        forgetEverythingInFlight()
        lastWords = nil
        transcript = ""
        isEditingTranscript = false
        editSnapshot = nil
        state = .waiting
        collapseAfterSendToken += 1
    }

    /// Voice mode ended. `clearTranscript: false` keeps the text the keyboard composer carries on with.
    func reset(clearTranscript: Bool) {
        forgetEverythingInFlight()
        if clearTranscript { transcript = "" }
        isEditingTranscript = false
        editSnapshot = nil
        state = .waiting
    }

    private func forgetEverythingInFlight() {
        closeCapture()
        stopWaitingForFinalSegment()
        afterTranscription = nil
        discardsLateSegments = true
        pendingSegments = []
        cancelForceFlush()
        forgetKeptAudio()
        cancelAttempts()
        transcribeError = nil
        startError = nil
    }

    private func forgetKeptAudio() {
        cancelCountdown()
        keptAudio = nil
        canManualRetry = false
    }

    /// Stops what is on its way to a recognizer. Kept retry audio stays: a pause must not lose those words.
    func cancelTranscription() {
        afterTranscription = nil
        stopCaptions(clearing: true)
        cancelAttempts()
    }

    private func cancelAttempts() {
        attempts.values.forEach { $0.cancel() }
        attempts = [:]
        updateIsTranscribing()
    }

    private func updateIsTranscribing() {
        let busy = !attempts.isEmpty
        if isTranscribing != busy { isTranscribing = busy }
        if !busy { runAfterTranscriptionIfSettled() }
    }

    // MARK: Transcript

    func setTranscript(_ text: String) { transcript = text }

    func clearTranscript() { transcript = "" }

    /// Removes the words written last, and nothing around them. False when they are not there any more.
    func takeBackLastWords() -> Bool {
        guard let words = lastWords else { return false }
        lastWords = nil
        if let range = transcript.range(of: " " + words, options: .backwards) {
            transcript.removeSubrange(range)
        } else if transcript.hasPrefix(words) {
            transcript = String(transcript.dropFirst(words.count).drop { $0 == " " })
        } else {
            return false
        }
        return true
    }

    func beginEditing() {
        guard !isEditingTranscript else { return }
        isEditingTranscript = true
        editSnapshot = transcript
        afterTranscription = nil
        closeCapture()
        stopWaitingForFinalSegment()
        pendingSegments = []
        cancelForceFlush()
        state = .result
    }

    func endEditing(resume: Bool) {
        guard isEditingTranscript else { return }
        isEditingTranscript = false
        state = .waiting
        if let before = editSnapshot, !before.isEmpty, !transcript.isEmpty, before != transcript {
            dependencies.recordEdit(before, transcript, PhoneticNormalizerRegistry.normalizedLocaleKey(language))
        }
        editSnapshot = nil
        if resume { startCapture() }
    }

    // MARK: Segments

    private func receive(_ audio: Data, reason: SegmentEndReason) {
        guard !audio.isEmpty, !isEditingTranscript, !discardsLateSegments else { return }
        pendingSegments.append(audio)
        cancelForceFlush()
        #if DEBUG
        lastSegmentEnd = "\(reason)"
        #endif
        let held = pendingSegments.reduce(0) { $0 + Self.wavDurationSeconds($1) }
        let minimum = conversationalCapture ? Self.minimumConversationalUtterance : Self.minimumUtterance
        switch reason {
        case .silenceDetected:
            closeCapture(keepingCaption: true)
            state = .waiting
            guard held >= minimum else {
                pendingSegments = []
                liveTranscript = ""
                if held > Self.quietDiscard { report(.tooShort(seconds: held)) }
                captureEvents.send(.endedWithoutUtterance(.discarded))
                return
            }
            flushPending()
        case .maxLengthReached:
            flushPending()
        case .manualFlush:
            if awaitingFinalSegment {
                // The finish asked for this segment: it goes now, however short.
                stopWaitingForFinalSegment()
                flushPending()
                runAfterTranscriptionIfSettled()
            } else if held >= minimum {
                flushPending()
            } else {
                forceFlushTimer = timer(after: Self.forceFlushDelay) { [weak self] in self?.flushPending() }
            }
        }
    }

    private func flushPending() {
        cancelForceFlush()
        guard !pendingSegments.isEmpty else { return }
        let segments = pendingSegments
        pendingSegments = []
        guard let merged = Self.mergeWavSegments(segments) else {
            liveTranscript = ""
            report(.noSpeechRecognized)
            captureEvents.send(.endedWithoutUtterance(.noSpeech))
            return
        }
        transcribe(KeptAudio(data: merged, language: language), kind: .handOff, segmentCount: segments.count)
    }

    private func cancelForceFlush() {
        forceFlushTimer?.cancel()
        forceFlushTimer = nil
    }

    // MARK: Transcription

    private func transcribe(_ audio: KeptAudio, kind: AttemptKind, segmentCount: Int = 1) {
        guard !isEditingTranscript else { return }
        let onDevice = dependencies.onDevicePreference()
        let ordered = orderedRoutes()
        #if DEBUG
        VoiceInputCapture.shared.record(audioData: audio.data, model: ordered.first?.model, language: audio.language,
                                        onDeviceRecognition: onDevice, vadSegmentCount: segmentCount, vadEndReason: lastSegmentEnd,
                                        vadRunningDuration: engine.runningDuration)
        #endif
        let system = ordered.isEmpty ? dependencies.systemRoute() : nil
        let request = VoiceRecognitionAudio(data: audio.data, language: audio.language, onDevice: onDevice)
        let id = nextAttemptId
        nextAttemptId += 1
        attempts[id] = Task { [weak self] in
            let outcome: Result<(text: String, routeId: String?), any Error>
            do {
                outcome = .success(try await VoiceRecognitionRoutes.recognize(request, routes: ordered, system: system))
            } catch {
                outcome = .failure(error)
            }
            self?.attemptEnded(id, outcome, audio: audio, kind: kind)
        }
        updateIsTranscribing()
    }

    /// The sticky route first, then the rest in order, wrapped around.
    private func orderedRoutes() -> [VoiceRecognizerRoute] {
        guard let index = routes.firstIndex(where: { $0.id == stickyRouteId }) else { return routes }
        return Array(routes[index...] + routes[..<index])
    }

    private var activeRouteIsSystem: Bool {
        guard let active = routes.first(where: { $0.id == stickyRouteId }) ?? routes.first else { return true }
        return active.isSystem
    }

    private func attemptEnded(_ id: Int, _ outcome: Result<(text: String, routeId: String?), any Error>,
                              audio: KeptAudio, kind: AttemptKind) {
        // Gone from `attempts` means cancelled: it reports nothing and owns nothing now.
        guard attempts[id] != nil else { return }
        defer {
            attempts[id] = nil
            updateIsTranscribing()
        }
        liveTranscript = ""
        switch outcome {
        case .failure(let error):
            guard !VoiceRecognitionRoutes.isCancellation(error) else { return }
            attemptFailed(error, audio: audio, kind: kind)
        case .success(let result):
            if let routeId = result.routeId { stickyRouteId = routeId }
            transcribeError = nil
            if result.text.isEmpty {
                report(.noSpeechRecognized)
                captureEvents.send(.endedWithoutUtterance(.noSpeech))
            } else if isEditingTranscript {
                report(.droppedWhileEditing)
            } else if acceptsWords?() == false {
                captureEvents.send(.wordsRefused)
            } else {
                lastWords = result.text
                transcript = transcript.isEmpty ? result.text : transcript + " " + result.text
                onTranscript?(transcript)
                finalUtteranceToken += 1
            }
        }
    }

    private func attemptFailed(_ error: any Error, audio: KeptAudio, kind: AttemptKind) {
        let detail = error.localizedDescription
        transcribeError = detail
        let transient = VoiceRecognitionRoutes.isTransient(error)
        let failure: VoiceInputFailure = error is VoiceRecognitionError ? .noUsableProvider : .transcribeFailed(detail)
        report(failure, showing: !transient)
        defer { captureEvents.send(.transcriptionFailed) }
        guard transient else { return }
        keep(audio)
        guard countdownTask == nil else { return }
        if kind == .handOff {
            startRetryCountdown()
        } else {
            canManualRetry = true
        }
    }

    /// A second segment failing while one is already kept joins it, so neither is lost.
    private func keep(_ audio: KeptAudio) {
        guard let kept = keptAudio else {
            keptAudio = audio
            return
        }
        keptAudio = KeptAudio(data: Self.mergeWavSegments([kept.data, audio.data]) ?? audio.data, language: kept.language)
    }

    private func startRetryCountdown() {
        canManualRetry = false
        let sleep = dependencies.sleep
        countdownTask = Task { [weak self] in
            // No strong self across a sleep: a countdown must not keep a closed host's view model alive to retry.
            for remaining in stride(from: Self.retryCountdownSeconds, to: 0, by: -1) {
                self?.retryCountdown = remaining
                do { try await sleep(1) } catch { return }
                guard !Task.isCancelled else { return }
            }
            self?.countdownEnded()
        }
    }

    private func countdownEnded() {
        countdownTask = nil
        retryCountdown = nil
        retryKeptAudio(kind: .automaticRetry)
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        retryCountdown = nil
    }

    func manualRetry() {
        guard canManualRetry, !isEditingTranscript else { return }
        retryKeptAudio(kind: .manualRetry)
    }

    private func retryKeptAudio(kind: AttemptKind) {
        // The editor would drop the result; leave it for the Retry button after editing.
        guard !isEditingTranscript else {
            canManualRetry = keptAudio != nil
            return
        }
        guard let audio = keptAudio else { return }
        keptAudio = nil
        canManualRetry = false
        transcribe(audio, kind: kind)
    }

    // MARK: Timers

    private func timer(after seconds: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        let sleep = dependencies.sleep
        let delay = seconds.isFinite ? max(0, seconds) : 0
        return Task { @MainActor in
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled else { return }
            fire()
        }
    }

    private func scheduleIdleTimer() {
        idleTimer?.cancel()
        idleTimer = timer(after: idlePauseInterval) { [weak self] in
            guard let self else { return }
            if engine.isSpeaking {
                scheduleIdleTimer()
            } else {
                stopListening()
                captureEvents.send(.endedWithoutUtterance(.idle))
            }
        }
    }

    private func cancelCaptureTimers() {
        for timer in [idleTimer, sessionTimer, backgroundTimer] { timer?.cancel() }
        idleTimer = nil
        sessionTimer = nil
        backgroundTimer = nil
    }

    func enteredBackground() {
        guard engine.isRunning, !keepsRecordingInBackground else { return }
        backgroundTimer?.cancel()
        backgroundTimer = timer(after: Self.backgroundGrace) { [weak self] in self?.stopListening() }
    }

    func returnedToForeground() {
        backgroundTimer?.cancel()
        backgroundTimer = nil
    }

    // MARK: Captions

    private func stopCaptions(clearing: Bool) {
        captions?.stop()
        captions = nil
        captionGeneration += 1
        if clearing, !liveTranscript.isEmpty { liveTranscript = "" }
    }

    private var captionGeneration = 0

    private func feedCaptions(_ pcm: Data, sampleRate: Double) {
        guard state == .recording, !isEditingTranscript, !isTranscribing, !captionsUnavailable, activeRouteIsSystem else { return }
        if captions == nil {
            let generation = captionGeneration
            captions = dependencies.startCaptions(language) { [weak self] event in
                guard let self, generation == captionGeneration else { return }
                switch event {
                case .partial(let text): liveTranscript = text
                case .ended: captionsUnavailable = true
                }
            }
            if captions == nil {
                captionsUnavailable = true
                return
            }
        }
        captions?.append(pcmData: pcm, sampleRate: sampleRate)
    }

    // MARK: Reporting

    private func report(_ failure: VoiceInputFailure, showing: Bool = true) {
        lastFailure = failure
        VoiceLog.log("[voice-input] failure \(failure.logTag)")
        if showing { dependencies.showFailure(failure) }
    }

    // MARK: WAV

    nonisolated static func wavDurationSeconds(_ wav: Data) -> Double { VoiceWavSegments.duration(wav) }

    nonisolated static func mergeWavSegments(_ segments: [Data]) -> Data? { VoiceWavSegments.merge(segments) }
}

extension VoiceInputViewModel: VoiceActivityDelegate {
    func voiceActivityDidStart() {
        guard !isEditingTranscript, !captureClosed else { return }
        // Speech means this view model is the one capturing, so it owns the shared flag it will clear later.
        claimCaptureFlag()
        state = .recording
        scheduleIdleTimer()
    }

    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason) {
        stopCaptions(clearing: false)
        receive(audioData, reason: reason)
    }

    func voiceActivityDidUpdate(pcmData: Data) {
        waveformLevels = VoiceWavSegments.waveformLevels(pcmData)
    }

    func voiceActivityDidCapture(pcmData: Data, sampleRate: Double) {
        feedCaptions(pcmData, sampleRate: sampleRate)
        onListeningSamples?(pcmData, sampleRate)
    }

    func voiceActivityInterrupted() {
        flushPending()
        closeCapture(keepingCaption: !attempts.isEmpty)
        if !isEditingTranscript { state = .waiting }
        startError = Self.interruptedMessage
        captureEvents.send(.interrupted)
    }
}
