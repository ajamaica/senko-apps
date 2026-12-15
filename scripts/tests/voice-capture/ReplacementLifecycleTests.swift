import AVFoundation
import Foundation
import XCTest
@preconcurrency import RealTimeCutVADLibrary
@preconcurrency @testable import Senko

@MainActor
final class ReplacementLifecycleTests: XCTestCase {
    func testStartupFailuresReleaseSessionAndTap() {
        for kind in 0..<4 {
            CaptureInputNode.rate = 48000
            VADWrapper.creationFails = kind == 0
            AVAudioEngine.failsStart = kind == 1
            CaptureExceptionFixture.results = kind == 2 ? [false, false] : kind == 3 ? [true, false] : []
            let before = BackgroundKeepAliveManager.shared.resumptions
            let detector = VoiceActivityDetector()
            XCTAssertThrowsError(try detector.start())
            XCTAssertFalse(detector.isRunning)
            XCTAssertFalse(AudioSessionCoordinator.shared.isCapturing)
            XCTAssertEqual(BackgroundKeepAliveManager.shared.resumptions, before + 1)
            XCTAssertFalse(AVAudioEngine.latest?.inputNode.hasTap ?? true)
            detector.stop()
            XCTAssertEqual(BackgroundKeepAliveManager.shared.resumptions, before + 1)
            VADWrapper.creationFails = false; AVAudioEngine.failsStart = false; CaptureExceptionFixture.results = []
        }
    }
    func testTapExceptionRetriesWithDefaultFormat() throws {
        CaptureExceptionFixture.results = [false, true]
        let detector = VoiceActivityDetector()
        try detector.start()
        XCTAssertTrue(detector.isRunning)
        XCTAssertTrue(AVAudioEngine.latest?.inputNode.hasTap ?? false)
        detector.stop()
    }
    func testFlushAtExactMinimumCommitsBeforeImmediateStop() async throws {
        let observer = LifecycleObserver()
        let detector = VoiceActivityDetector()
        detector.delegate = observer
        try detector.start()
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 9600))
        await eventually { VADWrapper.latest?.lastBatchCount == 9600 }
        detector.voiceStarted()
        detector.flush()
        detector.stop()
        XCTAssertEqual(observer.ends.count, 1)
        XCTAssertEqual(observer.ends.first?.count, 19244)
        XCTAssertEqual(observer.reasons.first, .manualFlush)
    }
    func testStopFencesQueuedAndOldVADCallbacksAcrossRestart() async throws {
        let observer = LifecycleObserver()
        let detector = VoiceActivityDetector()
        detector.delegate = observer
        try detector.start()
        let oldDelegate = try XCTUnwrap(VADWrapper.latest?.delegate)
        let oldTap = try XCTUnwrap(AVAudioEngine.latest?.inputNode.savedTap)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        pcm.frameLength = 512
        pcm.floatChannelData![0].initialize(repeating: 0.25, count: 512)
        detector.voiceStarted() // Its main-thread callback is queued, then invalidated.
        detector.stop()
        try detector.start()
        oldDelegate.voiceStarted()
        oldDelegate.voiceEnded(withWavData: Data([1]))
        oldTap(pcm, AVAudioTime(sampleTime: 0, atRate: 48000))
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(observer.starts, 0)
        XCTAssertTrue(observer.ends.isEmpty)
        XCTAssertEqual(observer.captures, 0)
        XCTAssertFalse(detector.isSpeaking)
        detector.stop()
    }
    func testInterruptionPreservesSegmentAndIgnoresShouldResumeBit() async throws {
        let observer = LifecycleObserver()
        let detector = VoiceActivityDetector()
        detector.delegate = observer
        try detector.start()
        let old = try XCTUnwrap(AVAudioEngine.latest)
        old.inputNode.send(Array(repeating: 0.25, count: 24000))
        await eventually { VADWrapper.latest?.lastBatchCount == 24000 }
        detector.voiceStarted()
        old.isRunning = false
        interruption(.began)
        await eventually { !old.inputNode.hasTap }
        XCTAssertTrue(detector.isSpeaking)
        interruption(.ended)
        await eventually { AVAudioEngine.latest !== old && AVAudioEngine.latest?.isRunning == true }
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 12000))
        await eventually { VADWrapper.latest?.lastBatchCount == 12000 }
        detector.voiceEnded(withWavData: Data())
        await eventually { observer.ends.count == 1 }
        XCTAssertEqual(observer.ends.first?.count, 72044)
        XCTAssertEqual(observer.interruptions, 0)
        detector.stop()
    }
    func testSpuriousInterruptionDoesNotTearDownRunningEngine() async throws {
        let detector = VoiceActivityDetector()
        try detector.start()
        let engine = AVAudioEngine.latest
        interruption(.began)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(AVAudioEngine.latest === engine)
        XCTAssertTrue(engine?.isRunning ?? false)
        XCTAssertTrue(engine?.inputNode.hasTap ?? false)
        detector.stop()
    }
    func testResumeFailureStopsAndNotifiesOnce() async throws {
        let observer = LifecycleObserver()
        let detector = VoiceActivityDetector()
        detector.delegate = observer
        try detector.start()
        AVAudioEngine.latest?.isRunning = false
        AVAudioEngine.failsStart = true
        defer { AVAudioEngine.failsStart = false }
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await eventually { observer.interruptions == 1 }
        XCTAssertFalse(detector.isRunning)
        XCTAssertFalse(AudioSessionCoordinator.shared.isCapturing)
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(10))
        XCTAssertEqual(observer.interruptions, 1)
    }
    func testChangedHardwareRateStopsInsteadOfMixingRatesInOneWAV() async throws {
        CaptureInputNode.rate = 48000
        let observer = LifecycleObserver()
        let detector = VoiceActivityDetector()
        detector.delegate = observer
        try detector.start()
        AVAudioEngine.latest?.isRunning = false
        CaptureInputNode.rate = 16000
        defer { CaptureInputNode.rate = 48000 }
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await eventually { observer.interruptions == 1 }
        XCTAssertFalse(detector.isRunning)
        XCTAssertFalse(AudioSessionCoordinator.shared.isCapturing)
    }
    func testDebugRecordingRetainsHardwareRateAfterStop() async throws {
        CaptureInputNode.rate = 16000
        defer { CaptureInputNode.rate = 48000 }
        let detector = VoiceActivityDetector()
        try detector.start()
        let id = try XCTUnwrap(detector.currentSessionId)
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 4000))
        await eventually { VADWrapper.latest?.lastBatchCount == 4000 }
        detector.stop()
        await eventually { VoiceInputCapture.shared.recording(id) != nil }
        let audio = try XCTUnwrap(VoiceInputCapture.shared.recording(id))
        let rate = (0..<4).reduce(UInt32(0)) { $0 | UInt32(audio[24 + $1]) << ($1 * 8) }
        XCTAssertEqual(rate, 16000)
        XCTAssertEqual(audio.count, 8044)
    }
    func testValidRecordingDeliversVADEventsOnMainThenIgnoresStoppedEvents() async throws {
        let observer = LifecycleObserver()
        let detector = VoiceActivityDetector()
        detector.delegate = observer
        try detector.start()
        defer { detector.stop() }
        detector.voiceStarted()
        XCTAssertTrue(detector.isSpeaking)
        await eventually { observer.starts == 1 }
        let fallback = Data([1, 2, 3, 4])
        detector.voiceEnded(withWavData: fallback)
        XCTAssertFalse(detector.isSpeaking)
        detector.voiceDidContinue(withPCMFloat: fallback)
        await eventually { observer.ends.count == 1 && observer.updates == 1 }
        XCTAssertEqual(observer.ends, [fallback])
        XCTAssertTrue(observer.callbacksOnMain)
        detector.stop()
        detector.voiceStarted()
        detector.voiceEnded(withWavData: fallback)
        detector.voiceDidContinue(withPCMFloat: fallback)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(detector.isSpeaking)
        XCTAssertEqual(observer.starts, 1)
        XCTAssertEqual(observer.ends.count, 1)
        XCTAssertEqual(observer.updates, 1)
    }

    func testStopSkipsInferenceBacklog() throws {
        let detector = VoiceActivityDetector()
        try detector.start()
        let wrapper = try XCTUnwrap(VADWrapper.latest)
        let tap = try XCTUnwrap(AVAudioEngine.latest?.inputNode.savedTap)
        let gate = DispatchSemaphore(value: 0)
        let entered = DispatchSemaphore(value: 0)
        VADWrapper.onProcess = { entered.signal(); gate.wait() }
        defer { VADWrapper.onProcess = nil; gate.signal(); detector.stop() }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        pcm.frameLength = 512
        pcm.floatChannelData![0].initialize(repeating: 0.25, count: 512)
        let time = AVAudioTime(sampleTime: 0, atRate: 48000)
        tap(pcm, time)
        XCTAssertEqual(entered.wait(timeout: .now() + 1), .success)
        for _ in 0..<30 { tap(pcm, time) }
        let released = CaptureReleaseFlag()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            released.mark()
            // Enough permits also let a broken implementation finish and fail
            // the sample-count assertion, instead of hanging the test process.
            for _ in 0..<31 { gate.signal() }
        }
        // VoiceInputViewModel checks these before it reaches stop(). All three
        // must return while inference is still blocked, without draining frames.
        XCTAssertTrue(detector.isRunning)
        XCTAssertFalse(detector.isSpeaking)
        XCTAssertGreaterThanOrEqual(detector.runningDuration, 0)
        XCTAssertFalse(released.value)
        detector.stop()
        XCTAssertFalse(detector.isRunning)
        XCTAssertFalse(detector.isSpeaking)
        XCTAssertEqual(detector.runningDuration, 0)
        XCTAssertEqual(wrapper.processedSamples, 512)
        XCTAssertFalse(detector.isRunning)
    }

    private func interruption(_ type: AVAudioSession.InterruptionType) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
    }
    private func eventually(file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) async {
        for _ in 0..<200 { if predicate() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(predicate(), "Callback did not arrive", file: file, line: line)
    }
}

private final class LifecycleObserver: VoiceActivityDelegate {
    var starts = 0, captures = 0, interruptions = 0, updates = 0
    var callbacksOnMain = true
    private func checkThread() { callbacksOnMain = callbacksOnMain && Thread.isMainThread }
    var ends: [Data] = []
    var reasons: [SegmentEndReason] = []
    func voiceActivityDidStart() { checkThread(); starts += 1 }
    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason) { checkThread(); ends.append(audioData); reasons.append(reason) }
    func voiceActivityDidUpdate(pcmData: Data) { checkThread(); updates += 1 }
    func voiceActivityDidCapture(pcmData: Data, sampleRate: Double) { checkThread(); captures += 1 }
    func voiceActivityInterrupted() { checkThread(); interruptions += 1 }
}

private final class CaptureReleaseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    var value: Bool { lock.withLock { released } }
    func mark() { lock.withLock { released = true } }
}
