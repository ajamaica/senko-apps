import AVFoundation
import Foundation
import XCTest
@preconcurrency import RealTimeCutVADLibrary
@preconcurrency @testable import Senko

@MainActor
final class CaptureContractTests: XCTestCase {
    func testPublicDefaults() throws {
        let config = VoiceActivityDetector.Configuration()
        let detector = VoiceActivityDetector()
        func requireMarkers<T: Copyable & Escapable>(_ value: T) {}
        requireMarkers(detector)
        XCTAssertEqual(detector.maxSegmentSeconds, 60)
        XCTAssertFalse(detector.conversationalCapture)
        XCTAssertEqual(config.startProbability, 0.5)
        XCTAssertEqual(config.endProbability, 0.5)
        XCTAssertEqual(config.voiceStartTrueRatio, 0.5)
        XCTAssertEqual(config.voiceEndFalseRatio, 0.95)
        XCTAssertEqual(config.voiceStartFrameCount, 10)
        XCTAssertEqual(config.voiceEndFrameCount, 156)
        XCTAssertFalse(detector.isRunning)
        XCTAssertFalse(detector.isSpeaking)
        XCTAssertEqual(detector.runningDuration, 0)
    }

    func testCoordinatorPrioritiesAndIdempotence() {
        let coordinator = AudioSessionCoordinator.shared
        for intent in [AudioSessionCoordinator.Intent.capture, .mediaAttachment, .replyTTS, .backgroundKeepAlive] { coordinator.end(intent) }
        let session = AVAudioSession.sharedInstance()
        XCTAssertTrue(coordinator.beginAndWait(.backgroundKeepAlive))
        XCTAssertEqual(session.category, .playback)
        XCTAssertEqual(session.categoryOptions, .mixWithOthers)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(session.mode, .spokenAudio)
        XCTAssertEqual(session.categoryOptions, .duckOthers)
        let count = session.calls.count
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertEqual(session.calls.count, count)
        XCTAssertTrue(coordinator.beginAndWait(.capture))
        XCTAssertTrue(coordinator.isCapturing)
        XCTAssertEqual(session.category, .record)
        XCTAssertEqual(session.mode, .measurement)
        XCTAssertEqual(session.categoryOptions, [])
        coordinator.end(.capture)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        XCTAssertFalse(coordinator.isCapturing)
        XCTAssertEqual(session.mode, .spokenAudio)
        let player = VoiceOutputPlayer.shared
        let stops = player.stops
        XCTAssertTrue(coordinator.beginAndWait(.mediaAttachment))
        XCTAssertEqual(player.stops, stops + 1)
        XCTAssertEqual(session.mode, .default)
        coordinator.end(.mediaAttachment)
        coordinator.end(.replyTTS)
        coordinator.end(.backgroundKeepAlive)
    }

    func testCaptureBackfillAndCanonicalWAV() async throws {
        CaptureInputNode.rate = 48000
        let recorder = CaptureRecorder()
        let detector = VoiceActivityDetector()
        detector.delegate = recorder
        XCTAssertNil(detector.currentSessionId)
        try detector.start()
        XCTAssertNotNil(detector.currentSessionId)
        defer { detector.stop() }
        XCTAssertTrue(detector.isRunning)
        XCTAssertEqual(VADWrapper.latest?.endFrames, 156)
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 96000))
        await eventually { !recorder.captured.isEmpty }
        detector.voiceStarted()
        await eventually { recorder.starts == 1 }
        detector.voiceEnded(withWavData: Data([1, 2]))
        await eventually { recorder.ended.count == 1 }
        let data = try XCTUnwrap(recorder.ended.first?.0)
        XCTAssertEqual(data.count, 44 + 72000 * 2)
        XCTAssertEqual(word(data, 24), 48000)
        XCTAssertEqual(Array(data[44..<46]), [255, 31])
        XCTAssertEqual(recorder.ended.first?.1, .silenceDetected)
        XCTAssertEqual(recorder.captured.first?.1, 48000)
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 19200))
        await eventually { recorder.captured.count == 2 }
        detector.voiceStarted()
        detector.voiceEnded(withWavData: Data())
        await eventually { recorder.ended.count == 2 }
        XCTAssertEqual(recorder.ended.last?.0.count, 44 + 19200 * 2)
        detector.stop()
        XCTAssertNil(detector.currentSessionId)
    }

    func testManualRawAndMaximumLengthSegments() async throws {
        let recorder = CaptureRecorder()
        let detector = VoiceActivityDetector()
        detector.delegate = recorder
        detector.conversationalCapture = true
        detector.maxSegmentSeconds = 1
        try detector.start()
        defer { detector.stop() }
        XCTAssertEqual(VADWrapper.latest?.endFrames, 47)
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 4800))
        await eventually { recorder.captured.count == 1 && (VADWrapper.latest?.processedSamples ?? 0) >= 4800 }
        detector.voiceStarted()
        detector.flush()
        XCTAssertFalse(detector.isSpeaking)
        await Task.yield()
        XCTAssertTrue(recorder.ended.isEmpty)
        XCTAssertFalse(detector.flushRawFallback())
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 28800))
        await eventually { recorder.captured.count == 2 }
        XCTAssertTrue(detector.flushRawFallback())
        await eventually { recorder.ended.count == 1 }
        XCTAssertEqual(recorder.ended[0].1, .manualFlush)
        XCTAssertEqual(recorder.ended[0].0.count, 44 + 28800 * 2)
        detector.voiceStarted()
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 48000))
        await eventually { recorder.ended.count == 2 }
        guard recorder.ended.count >= 2 else { return }
        XCTAssertEqual(recorder.ended[1].1, .maxLengthReached)
        XCTAssertTrue(detector.isSpeaking)
        AVAudioEngine.latest?.inputNode.send(Array(repeating: 0.25, count: 10080))
        await eventually { recorder.captured.count == 4 && VADWrapper.latest?.lastBatchCount == 10080 }
        detector.flush()
        await eventually { recorder.ended.count == 3 }
        guard recorder.ended.count == 3 else { return }
        XCTAssertEqual(recorder.ended[2].0.count, 44 + 10080 * 2)
        XCTAssertEqual(recorder.ended[2].1, .manualFlush)
    }

    func testExternalAudioLatch() async {
        let player = VoiceOutputPlayer.shared
        for (playing, synthesizing) in [(false, false), (true, false), (false, true)] {
            player.isPlaying = playing
            player.isSynthesizing = synthesizing
            player.isPaused = false
            let pauses = player.pauses, resumes = player.resumes
            let center = NotificationCenter.default
            center.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
            try? await Task.sleep(for: .milliseconds(10))
            center.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
            try? await Task.sleep(for: .milliseconds(10))
            // Baseline pauses even idle/user-paused playback. The replacement
            // deliberately limits the latch to active playback or synthesis.
            let expected = ProcessInfo.processInfo.environment["SENKO_CAPTURE_BASELINE"] == "1" ? 1 : (playing || synthesizing ? 1 : 0)
            XCTAssertEqual(player.pauses - pauses, expected)
            XCTAssertEqual(player.resumes - resumes, expected)
        }
        player.isPlaying = false; player.isSynthesizing = false
    }

    func testCustomConfigurationAndHardwareRateMapping() throws {
        defer { CaptureInputNode.rate = 48000 }
        var config = VoiceActivityDetector.Configuration()
        config.startProbability = 0.6; config.endProbability = 0.7
        config.voiceStartTrueRatio = 0.8; config.voiceEndFalseRatio = 0.9
        config.voiceStartFrameCount = 3; config.voiceEndFrameCount = 8
        for (rate, expected): (Double, SL) in [(8000, .SAMPLERATE_8), (16000, .SAMPLERATE_16), (24000, .SAMPLERATE_24), (48000, .SAMPLERATE_48), (44100, .SAMPLERATE_48)] {
            CaptureInputNode.rate = rate
            let detector = VoiceActivityDetector(configuration: config)
            try detector.start()
            XCTAssertEqual(VADWrapper.latest?.sampleRate, expected)
            XCTAssertEqual(VADWrapper.latest?.model, .v5)
            XCTAssertEqual(VADWrapper.latest?.startFrames, 3)
            XCTAssertEqual(VADWrapper.latest?.endFrames, 8)
            XCTAssertEqual(VADWrapper.latest?.thresholds, [0.6, 0.7, 0.8, 0.9])
            detector.stop()
        }
    }
    func testMicrophonePermissionMappingAndRequest() async {
        for (status, expected): (AVAudioSession.RecordPermission, VoiceActivityDetector.MicrophonePermission) in [(.granted, .granted), (.denied, .denied), (.undetermined, .undetermined)] {
            AVAudioApplication.shared.recordPermission = status
            XCTAssertEqual(VoiceActivityDetector.microphonePermission, expected)
        }
        let granted = await VoiceActivityDetector.requestMicrophonePermission()
        XCTAssertTrue(granted)
        AVAudioApplication.shared.recordPermission = .granted
    }

    private func eventually(file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) async {
        for _ in 0..<200 { if predicate() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(predicate(), "Callback did not arrive", file: file, line: line)
    }
    private func word(_ data: Data, _ index: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(data[index + $1]) << ($1 * 8) } }
}

private final class CaptureRecorder: VoiceActivityDelegate {
    var starts = 0
    var ended: [(Data, SegmentEndReason)] = []
    var captured: [(Data, Double)] = []
    func voiceActivityDidStart() { starts += 1 }
    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason) { ended.append((audioData, reason)) }
    func voiceActivityDidUpdate(pcmData: Data) {}
    func voiceActivityDidCapture(pcmData: Data, sampleRate: Double) { captured.append((pcmData, sampleRate)) }
    func voiceActivityInterrupted() {}
}
