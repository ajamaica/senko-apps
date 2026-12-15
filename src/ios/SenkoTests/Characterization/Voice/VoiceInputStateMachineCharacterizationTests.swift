import Speech
import XCTest
@testable import Senko

/// Voice spec §6, §7 / §17.3 G1, G3, G18 (audio-free parts): WAV helpers, the
/// VAD's event entry points, and the voice-input view model's segment state
/// machine driven through its VAD delegate with synthetic WAVs.
///
/// No voice group is configured, so transcription goes to the System engine,
/// which refuses without Speech permission (the test host never has it). That
/// refusal is the observable "a transcription was attempted" signal.
@MainActor
final class VoiceInputStateMachineCharacterizationTests: XCTestCase {
    private var swap: SharedProviderConfigSwap?
    private var savedInput: String?
    private let speechRefused = AppLocalized("Allow speech recognition in Settings to transcribe audio.")

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        var config = ProviderConfigStore.shared.config
        config.voiceInputGroupId = nil
        swap = SharedProviderConfigSwap(config)
        savedInput = VoiceSelectionStore.shared.inputEntryId
        VoiceSelectionStore.shared.inputEntryId = nil
    }

    override func tearDown() async throws {
        swap?.restore()
        VoiceSelectionStore.shared.inputEntryId = savedInput
        VoiceModePreference.shared.isCapturing = false
    }

    private func requireNoSpeechPermission() throws {
        if SFSpeechRecognizer.authorizationStatus() == .authorized {
            throw XCTSkip("Speech is authorized on this simulator; the refusal signal is not available")
        }
    }

    /// A canonical 16-bit mono PCM WAV of `seconds` at `rate` (silence).
    nonisolated static func wav(seconds: Double, rate: UInt32 = 16000) -> Data {
        let dataBytes = UInt32((Double(rate) * seconds).rounded()) * 2
        var d = Data("RIFF".utf8)
        func le32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        le32(36 + dataBytes); d.append(Data("WAVEfmt ".utf8)); le32(16); le16(1); le16(1)
        le32(rate); le32(rate * 2); le16(2); le16(16); d.append(Data("data".utf8)); le32(dataBytes)
        d.append(Data(count: Int(dataBytes)))
        return d
    }

    private func settle(_ seconds: Double = 0.3) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }

    private func waitFor(_ timeout: Double = 3, _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: G1 WAV helpers

    func testWavDurationAndMerge() {
        XCTAssertEqual(VoiceInputViewModel.wavDurationSeconds(Self.wav(seconds: 1.0, rate: 48000)), 1.0)
        XCTAssertEqual(VoiceInputViewModel.wavDurationSeconds(Self.wav(seconds: 0.5)), 0.5)
        XCTAssertEqual(VoiceInputViewModel.wavDurationSeconds(Data(count: 44)), 0)
        let header = Self.wav(seconds: 0)
        var a = Self.wav(seconds: 0); a.append(Data(repeating: 1, count: 10))
        var b = Self.wav(seconds: 0); b.append(Data(repeating: 2, count: 6))
        let merged = try? XCTUnwrap(VoiceInputViewModel.mergeWavSegments([header, a, b]))
        XCTAssertEqual(merged?.count, 60)
        XCTAssertEqual(merged.map { le32($0, 4) }, 52)
        XCTAssertEqual(merged.map { le32($0, 40) }, 16)
        XCTAssertEqual(merged?.suffix(16), Data(repeating: 1, count: 10) + Data(repeating: 2, count: 6))
        XCTAssertNil(VoiceInputViewModel.mergeWavSegments([header]))
        XCTAssertEqual(VoiceInputViewModel.mergeWavSegments([a]), a, "one segment is returned as-is")
    }

    private func le32(_ d: Data, _ offset: Int) -> UInt32 {
        d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian
    }

    // MARK: G3 VAD event entry points

    final class Recorder: VoiceActivityDelegate {
        var starts = 0
        var ends: [(Data, SegmentEndReason)] = []
        var updates: [Data] = []
        func voiceActivityDidStart() { starts += 1 }
        func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason) { ends.append((audioData, reason)) }
        func voiceActivityDidUpdate(pcmData: Data) { updates.append(pcmData) }
    }

    func testStoppedVADEventsAreIgnored() async {
        let vad = VoiceActivityDetector()
        let rec = Recorder()
        vad.delegate = rec
        XCTAssertFalse(vad.isRunning)
        XCTAssertEqual(vad.runningDuration, 0)
        vad.voiceStarted()
        vad.voiceEnded(withWavData: Data([1, 2, 3, 4]))
        vad.voiceDidContinue(withPCMFloat: Data([1, 2, 3, 4]))
        vad.flush()
        XCTAssertFalse(vad.flushRawFallback())
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(vad.isSpeaking)
        XCTAssertEqual(rec.starts, 0)
        XCTAssertTrue(rec.ends.isEmpty)
        XCTAssertTrue(rec.updates.isEmpty)
    }

    func testVADConfigurationDefaults() {
        let c = VoiceActivityDetector.Configuration()
        XCTAssertEqual(c.voiceStartFrameCount, 10)
        XCTAssertEqual(c.voiceEndFrameCount, 156)
        XCTAssertEqual(c.startProbability, 0.5)
        XCTAssertEqual(c.endProbability, 0.5)
        XCTAssertEqual(c.voiceStartTrueRatio, 0.5)
        XCTAssertEqual(c.voiceEndFalseRatio, 0.95)
        XCTAssertEqual(VoiceActivityDetector().maxSegmentSeconds, 60)
    }

    // MARK: G18 view-model state machine

    func testSilenceSegmentBelowTwoSecondsIsDiscardedWithTooShort() async {
        let vm = VoiceInputViewModel()
        VoiceModePreference.shared.isCapturing = true
        vm.voiceActivityDidStart()
        XCTAssertEqual(vm.state, .recording)
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 1.5), reason: .silenceDetected)
        XCTAssertEqual(vm.state, .waiting)
        XCTAssertFalse(VoiceModePreference.shared.isCapturing, "silence ends the capture")
        XCTAssertEqual(vm.lastFailure?.logTag, "tooShort")
        XCTAssertFalse(vm.isTranscribing)
    }

    func testTinySilenceSegmentIsDiscardedQuietly() async {
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 0.25), reason: .silenceDetected)
        XCTAssertNil(vm.lastFailure, "≤ 0.3 s is not reported")
    }

    func testLongEnoughSilenceSegmentIsTranscribed() async throws {
        try requireNoSpeechPermission()
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 2.5), reason: .silenceDetected)
        await waitFor { vm.transcribeError != nil }
        XCTAssertEqual(vm.transcribeError, speechRefused)
        XCTAssertEqual(vm.lastFailure?.logTag, "transcribeFailed")
        XCTAssertFalse(vm.canManualRetry, "non-transient errors forget the audio")
        XCTAssertNil(vm.retryCountdown)
        XCTAssertEqual(vm.transcript, "")
    }

    func testConversationalMinimumIsPointTwoSeconds() async throws {
        try requireNoSpeechPermission()
        let vm = VoiceInputViewModel()
        vm.conversationalCapture = true
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 0.3), reason: .silenceDetected)
        await waitFor { vm.transcribeError != nil }
        XCTAssertEqual(vm.transcribeError, speechRefused)
    }

    func testMaxLengthSegmentIsTranscribedWithoutGate() async throws {
        try requireNoSpeechPermission()
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 0.5), reason: .maxLengthReached)
        await waitFor { vm.transcribeError != nil }
        XCTAssertEqual(vm.transcribeError, speechRefused)
    }

    func testHeaderOnlyMaxLengthSegmentReportsNoSpeech() async {
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 0), reason: .maxLengthReached)
        XCTAssertEqual(vm.lastFailure?.logTag, "noSpeechRecognized")
        vm.voiceActivityDidEnd(audioData: Data(), reason: .maxLengthReached)
        XCTAssertEqual(vm.lastFailure?.logTag, "noSpeechRecognized", "empty audio is ignored")
    }

    func testManualSubThresholdSegmentIsForceFlushedAfterFiveSeconds() async throws {
        try requireNoSpeechPermission()
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 1.0), reason: .manualFlush)
        await settle(4.5)
        XCTAssertNil(vm.transcribeError, "held below the 2 s gate")
        await waitFor(3) { vm.transcribeError != nil }
        XCTAssertEqual(vm.transcribeError, speechRefused)
    }

    func testManualSegmentsAccumulateAcrossTheGate() async throws {
        try requireNoSpeechPermission()
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 1.2), reason: .manualFlush)
        await settle(0.2)
        XCTAssertNil(vm.transcribeError)
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 1.0), reason: .manualFlush)
        await waitFor { vm.transcribeError != nil }
        XCTAssertEqual(vm.transcribeError, speechRefused, "1.2 s + 1.0 s crosses the gate")
    }

    func testSegmentsAreDroppedWhileEditing() async {
        let vm = VoiceInputViewModel()
        vm.setTranscript("draft")
        vm.beginEditing()
        XCTAssertTrue(vm.isEditingTranscript)
        XCTAssertEqual(vm.state, .result)
        vm.voiceActivityDidStart()
        XCTAssertEqual(vm.state, .result, "speech start is ignored while editing")
        vm.voiceActivityDidEnd(audioData: Self.wav(seconds: 3), reason: .silenceDetected)
        await settle()
        XCTAssertNil(vm.transcribeError)
        XCTAssertNil(vm.lastFailure)
        vm.endEditing(resume: false)
        XCTAssertFalse(vm.isEditingTranscript)
        XCTAssertEqual(vm.transcript, "draft")
    }

    func testInterruptedState() {
        let vm = VoiceInputViewModel()
        VoiceModePreference.shared.isCapturing = true
        vm.voiceActivityDidStart()
        vm.voiceActivityInterrupted()
        XCTAssertEqual(vm.state, .waiting)
        XCTAssertFalse(VoiceModePreference.shared.isCapturing)
        XCTAssertEqual(vm.startError, "Recording was interrupted — tap the mic to resume")
    }

    func testClearAndRearm() {
        let vm = VoiceInputViewModel()
        vm.setTranscript("hello")
        let token = vm.collapseAfterSendToken
        vm.clearAndRearm()
        XCTAssertEqual(vm.transcript, "")
        XCTAssertEqual(vm.state, .waiting)
        XCTAssertEqual(vm.collapseAfterSendToken, token + 1)
    }

    func testWaveformLevels() {
        let vm = VoiceInputViewModel()
        vm.voiceActivityDidUpdate(pcmData: Data())
        XCTAssertEqual(vm.waveformLevels, Array(repeating: 0.1, count: 20))
        let loud = [Float](repeating: 1.0, count: 40).withUnsafeBufferPointer { Data(buffer: $0) }
        vm.voiceActivityDidUpdate(pcmData: loud)
        XCTAssertEqual(vm.waveformLevels, Array(repeating: 0.95, count: 20))
        let few = [Float](repeating: 0, count: 5).withUnsafeBufferPointer { Data(buffer: $0) }
        vm.voiceActivityDidUpdate(pcmData: few)
        XCTAssertEqual(vm.waveformLevels, Array(repeating: 0.04, count: 5) + Array(repeating: 0.05, count: 15))
    }

    func testDefaultsAndFailureTaxonomy() {
        let vm = VoiceInputViewModel()
        XCTAssertEqual(vm.recordingSessionLimit, 300)
        XCTAssertEqual(vm.idlePauseInterval, 30)
        XCTAssertFalse(vm.keepsRecordingInBackground)
        XCTAssertEqual(vm.waveformLevels.count, 20)
        let tags: [(VoiceInputFailure, String, String)] = [
            (.tooShort(seconds: 1), "tooShort", "waveform.slash"),
            (.noSpeechRecognized, "noSpeechRecognized", "waveform.slash"),
            (.droppedWhileEditing, "droppedWhileEditing", "pencil.slash"),
            (.micPermissionDenied, "micPermissionDenied", "mic.slash.fill"),
            (.speechPermissionDenied, "speechPermissionDenied", "mic.slash.fill"),
            (.noUsableProvider, "noUsableProvider", "exclamationmark.triangle.fill"),
            (.transcribeFailed("x"), "transcribeFailed", "exclamationmark.triangle.fill"),
            (.startFailed("y"), "startFailed", "exclamationmark.triangle.fill"),
        ]
        for (f, tag, icon) in tags {
            XCTAssertEqual(f.logTag, tag)
            XCTAssertEqual(f.systemImage, icon, tag)
        }
        XCTAssertEqual(VoiceInputFailure.transcribeFailed("detail").message, "detail")
    }

    // MARK: Resolver rules reachable without a provider graph (G8)

    func testSystemOverrideRules() {
        let sentinel = SystemVoiceProvider.builtinProviderId
        VoiceSelectionStore.shared.inputEntryId = sentinel + "/system-asr-offline"
        XCTAssertEqual(VoiceProviderResolver.resolvedInputCandidates(loadBalanceSeed: 5).count, 0, "System override → []")
        XCTAssertNil(VoiceProviderResolver.resolvedInputEntry())
        XCTAssertEqual("\(VoiceProviderResolver.resolvedSystemInputMode())", "offline")
        VoiceSelectionStore.shared.inputEntryId = sentinel + "/system-asr-online"
        XCTAssertEqual("\(VoiceProviderResolver.resolvedSystemInputMode())", "online")
        VoiceSelectionStore.shared.inputEntryId = nil
        XCTAssertEqual("\(VoiceProviderResolver.resolvedSystemInputMode())", "auto")
        XCTAssertEqual(VoiceProviderResolver.inputModelLabel(), "System")
        XCTAssertNil(VoiceProviderResolver.inputGroupName(), "no group configured")
    }
}
