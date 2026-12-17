import AVFoundation
import Foundation
import XCTest
@preconcurrency @testable import Senko

@MainActor
final class VoiceCaptureTests: XCTestCase {
    func testCanonicalWAVClampsSamplesAndUsesHardwareRate() {
        let audio = CapturePCM.wav([0, 1, -1, 1.5], rate: 48000)
        XCTAssertEqual(audio.count, 52)
        XCTAssertEqual(String(decoding: audio[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(word(audio, 4), 44)
        XCTAssertEqual(String(decoding: audio[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(word(audio, 16), 16)
        XCTAssertEqual(word(audio, 24), 48000)
        XCTAssertEqual(word(audio, 28), 96000)
        XCTAssertEqual(word(audio, 40), 8)
        XCTAssertEqual(Array(audio[44...]), [0, 0, 255, 127, 1, 128, 255, 127])
        XCTAssertEqual(Array(audio[20..<24]), [1, 0, 1, 0])
        XCTAssertEqual(Array(audio[32..<36]), [2, 0, 16, 0])
    }
    func testWAVRejectsInvalidRateAndSanitizesNonfiniteSamples() {
        for rate in [0, -1, Double.nan, .infinity, Double(UInt32.max)] { XCTAssertTrue(CapturePCM.wav([0], rate: rate).isEmpty) }
        XCTAssertEqual(Array(CapturePCM.wav([.nan, .infinity], rate: 8000).suffix(4)), [0, 0, 0, 0])
    }
    func testNoiseGateAndSmoothedGain() {
        var gain = CaptureGain()
        for _ in 0..<20 { XCTAssertEqual(gain.process([0.001], speaking: false), [0.001]) }
        XCTAssertEqual(gain.gain, 1)
        XCTAssertEqual(gain.noise, 0.001 + 0.002 * pow(0.95, 20), accuracy: 0.000001)
        let result = gain.process([0.05], speaking: false)
        XCTAssertEqual(gain.gain, 1.42, accuracy: 0.000001)
        XCTAssertEqual(result[0], tanh(0.05 * 1.42), accuracy: 0.000001)
        let floor = gain.noise
        for _ in 0..<100 { _ = gain.process([0], speaking: true) }
        XCTAssertEqual(gain.noise, floor)
    }
    func testNoiseFloorBoundsAndEmptyFrames() {
        var gain = CaptureGain()
        XCTAssertEqual(gain.process([], speaking: false), [])
        for _ in 0..<2000 { _ = gain.process([0], speaking: false) }
        XCTAssertEqual(gain.noise, 0.0005)
        for _ in 0..<2000 { _ = gain.process([gain.noise * 2], speaking: false) }
        XCTAssertEqual(gain.noise, 0.02)
        XCTAssertLessThanOrEqual(gain.gain, 6)
    }
    func testRollingWindowTrimsAcrossChunksAndCompacts() {
        var window = CaptureSampleWindow()
        window.append([1, 2, 3], limit: 4)
        window.append([4, 5, 6], limit: 4)
        XCTAssertEqual(window.suffix(100), [3, 4, 5, 6])
        XCTAssertEqual(window.suffix(2), [5, 6])
        for i in 0..<2000 { window.append([Float(i)], limit: 4) }
        XCTAssertEqual(window.take(), [1996, 1997, 1998, 1999])
        XCTAssertEqual(window.count, 0)
        window.append([1, 2], limit: 0)
        XCTAssertEqual(window.suffix(2), [])
    }
    func testSegmentsBackfillResetAndContinueAfterMaximum() {
        var state = CaptureSegments()
        state.rate = 10
        XCTAssertNil(state.append(Array(repeating: 1, count: 20), maximumSeconds: 10))
        state.begin()
        XCTAssertEqual(state.segment.count, 15)
        XCTAssertEqual(state.end().count, 15)
        _ = state.append(Array(repeating: 2, count: 4), maximumSeconds: 10)
        state.begin()
        XCTAssertEqual(state.segment, [2, 2, 2, 2])
        let capped = state.append(Array(repeating: 3, count: 6), maximumSeconds: 1)
        XCTAssertEqual(capped?.count, 10)
        XCTAssertTrue(state.speaking)
        XCTAssertTrue(state.segment.isEmpty)
        _ = state.append([4, 4], maximumSeconds: 1)
        XCTAssertEqual(state.end(), [4, 4])
    }
    func testResumePreservesExistingSegmentInsteadOfDuplicatingBackfill() {
        var state = CaptureSegments()
        _ = state.append([1, 2, 3], maximumSeconds: 60)
        state.begin()
        _ = state.append([4], maximumSeconds: 60)
        state.begin()
        XCTAssertEqual(state.end(), [1, 2, 3, 4])
    }
    func testSessionPrioritiesOptionsAndNoRedundantActivation() {
        let hardware = CaptureSessionFixture()
        let coordinator = coordinator(hardware)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(hardware.current.mode, .spokenAudio)
        XCTAssertEqual(hardware.current.options, .duckOthers)
        let count = hardware.activations.count
        coordinator.begin(.backgroundKeepAlive)
        coordinator.end(.backgroundKeepAlive)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(hardware.activations.count, count)
        XCTAssertTrue(coordinator.beginAndWait(.capture))
        XCTAssertEqual(hardware.current.category, .record)
        XCTAssertEqual(hardware.current.mode, .measurement)
        coordinator.end(.capture)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(hardware.current.mode, .spokenAudio)
        hardware.current = .init(category: .playback, mode: .spokenAudio, options: .mixWithOthers)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(hardware.current.options, .duckOthers)
    }
    func testActivationFailureAllowsSameIntentRetry() async {
        let hardware = CaptureSessionFixture()
        hardware.failActivation = true
        let coordinator = coordinator(hardware)
        XCTAssertTrue(coordinator.beginAndWait(.capture))
        await Task.yield()
        await Task.yield()
        XCTAssertTrue(coordinator.beginAndWait(.capture))
        XCTAssertEqual(hardware.activations, [true, true])
        XCTAssertEqual(hardware.current.category, .record)
    }
    func testBoundedWaitAndQueuedProfilesUseActualSerialState() {
        let hardware = CaptureSessionFixture()
        let gate = DispatchSemaphore(value: 0)
        hardware.blockConfigure = gate
        let coordinator = coordinator(hardware)
        let before = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(coordinator.beginAndWait(.replyTTS, timeout: 0.01))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - before, 0.5)
        coordinator.begin(.capture)
        coordinator.end(.capture)
        gate.signal()
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(hardware.configurations.map(\.mode), [.spokenAudio, .measurement, .spokenAudio])
        XCTAssertEqual(hardware.current.mode, .spokenAudio)
    }
    func testFailedOlderApplyDoesNotHideLaterActivation() async {
        let hardware = CaptureSessionFixture()
        let gate = DispatchSemaphore(value: 0)
        hardware.blockConfigure = gate
        hardware.failActivation = true
        let coordinator = coordinator(hardware)
        XCTAssertFalse(coordinator.beginAndWait(.replyTTS, timeout: 0.01))
        coordinator.begin(.capture)
        gate.signal()
        XCTAssertTrue(coordinator.beginAndWait(.capture))
        await Task.yield()
        let count = hardware.activations.count
        XCTAssertTrue(coordinator.beginAndWait(.capture))
        XCTAssertEqual(hardware.activations.count, count)
        XCTAssertEqual(hardware.current.mode, .measurement)
    }
    func testExternalAudioLatchOnlyResumesWorkItPaused() async {
        let hardware = CaptureSessionFixture()
        let playback = CapturePlaybackFixture()
        let center = NotificationCenter()
        let coordinator = AudioSessionCoordinator(access: hardware.access, playback: playback.access, notifications: center)
        func post(_ kind: AVAudioSession.InterruptionType) {
            center.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: kind.rawValue])
        }
        post(.began); post(.ended)
        await settle()
        XCTAssertEqual(playback.pauses, 0)
        XCTAssertEqual(playback.resumes, 0)
        playback.active = true
        post(.began); post(.began)
        await settle()
        XCTAssertEqual(playback.pauses, 1)
        post(.ended); post(.ended)
        await settle()
        XCTAssertEqual(playback.resumes, 1)
        _ = coordinator
    }
    func testSilenceHintsRoutesAndPreemption() async {
        let hardware = CaptureSessionFixture()
        let playback = CapturePlaybackFixture()
        playback.active = true
        let center = NotificationCenter()
        let coordinator = AudioSessionCoordinator(access: hardware.access, playback: playback.access, notifications: center)
        center.post(name: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil,
            userInfo: [AVAudioSessionSilenceSecondaryAudioHintTypeKey: AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue])
        await settle()
        XCTAssertEqual(playback.pauses, 1)
        hardware.silenced = false
        center.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await settle()
        XCTAssertEqual(playback.resumes, 1)
        let preempted = expectation(description: "TTS preempted")
        let observer = center.addObserver(forName: AudioSessionCoordinator.replyTTSPreemptedNotification, object: nil, queue: nil) { _ in preempted.fulfill() }
        defer { center.removeObserver(observer) }
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertTrue(coordinator.beginAndWait(.mediaAttachment))
        XCTAssertEqual(playback.stops, 1)
        await fulfillment(of: [preempted], timeout: 1)
    }
    func testSileroVADv5LoadsAndScoresSilenceLow() throws {
        let engine = try XCTUnwrap(SileroVADv5Engine(), "Silero VAD v5 weights should load from bundle")
        let silence = [Float](repeating: 0, count: SileroVADv5Engine.frameSamples)
        var lastProb: Float = 1
        for _ in 0..<5 {
            lastProb = silence.withUnsafeBufferPointer { engine.process(frame: $0) }
        }
        XCTAssertTrue(lastProb.isFinite)
        XCTAssertLessThan(lastProb, 0.1)
    }

    private func coordinator(_ fixture: CaptureSessionFixture) -> AudioSessionCoordinator {
        AudioSessionCoordinator(access: fixture.access, playback: .init(shouldPause: { false }, pause: {}, resume: {}, stop: {}), notifications: NotificationCenter())
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(10)) }
    private func word(_ data: Data, _ index: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(data[index + $1]) << ($1 * 8) } }
}

private final class CaptureSessionFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = CaptureAudioProfile(category: .playback, mode: .default, options: [])
    private var configured: [CaptureAudioProfile] = []
    private var activated: [Bool] = []
    var failActivation = false
    var blockConfigure: DispatchSemaphore?
    var silenced = false
    var current: CaptureAudioProfile { get { lock.withLock { storage } } set { lock.withLock { storage = newValue } } }
    var configurations: [CaptureAudioProfile] { lock.withLock { configured } }
    var activations: [Bool] { lock.withLock { activated } }
    var access: CaptureSessionAccess {
        .init(profile: { [self] in current }, configure: { [self] profile in
            let gate = blockConfigure
            blockConfigure = nil
            gate?.wait()
            lock.withLock { storage = profile; configured.append(profile) }
        }, activate: { [self] active in
            lock.withLock { activated.append(active) }
            if active && failActivation { failActivation = false; throw NSError(domain: "fixture", code: 1) }
        }, silenceHint: { [self] in silenced })
    }
}
@MainActor private final class CapturePlaybackFixture {
    var active = false
    var pauses = 0, resumes = 0, stops = 0
    var access: CapturePlaybackAccess {
        .init(shouldPause: { [self] in active }, pause: { [self] in pauses += 1; active = false },
              resume: { [self] in resumes += 1 }, stop: { [self] in stops += 1 })
    }
}
