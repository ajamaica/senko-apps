import AVFoundation
import Foundation
import Speech
import XCTest
@preconcurrency @testable import Senko

@MainActor
final class NativeSpeechTests: XCTestCase {
    private let audio = VoicePCM.wav(Data(repeating: 0, count: 4410), sampleRate: 22050)

    func testLocaleExactMatchPrecedesPrefixAndDefaults() {
        let fallback = Locale(identifier: "zh-CN")
        let choices = ["en-GB", "en-US", "ja-JP"].map(Locale.init(identifier:))
        XCTAssertEqual(NativeSpeechLocalePolicy.resolve("EN-us", fallback: fallback, supported: choices).identifier, "en-US")
        XCTAssertEqual(NativeSpeechLocalePolicy.resolve("en", fallback: fallback, supported: choices).identifier, "en-GB")
        for value in [nil, "", "xx-ZZ"] as [String?] {
            XCTAssertEqual(NativeSpeechLocalePolicy.resolve(value, fallback: fallback, supported: choices), fallback)
        }
    }

    func testPrewarmCachesRecognizerAndChecksAuthorization() {
        let fixture = NativeRecognitionFixture()
        let provider = SystemVoiceProvider(services: fixture.services)
        XCTAssertTrue(provider.supportsVoiceInput)
        provider.prewarm(language: "en")
        provider.prewarm(language: "en-US")
        XCTAssertEqual(fixture.madeLocales, ["en-US"])
        fixture.authorized = false
        XCTAssertFalse(provider.supportsVoiceInput)
        XCTAssertTrue(provider.supportsVoiceOutput)
        provider.prewarm(language: "ja-JP")
        XCTAssertEqual(fixture.madeLocales, ["en-US"])
    }

    func testUnauthorizedAndUnavailableNeverStartRecognition() async {
        for authorized in [false, true] {
            let fixture = NativeRecognitionFixture()
            fixture.authorized = authorized
            fixture.available = false
            do { _ = try await SystemVoiceProvider(services: fixture.services).transcribe(.init(audioData: audio)); XCTFail("Expected unavailable speech") }
            catch VoiceProviderError.unsupported { }
            catch { XCTFail("Unexpected \(error)") }
            XCTAssertTrue(fixture.requests.isEmpty)
        }
    }

    func testHeaderOnlyAndInvalidAssetsNeverReachSpeechAndRemoveFiles() async throws {
        for bytes in [Data(count: 44), VoicePCM.wav(Data(), sampleRate: 22050) + Data([0, 0]), Data(repeating: 0, count: 100)] {
            let fixture = NativeRecognitionFixture()
            var services = fixture.services
            services.validateAudio = NativeSpeechAudioValidation.hasPlayableTrack
            do { _ = try await SystemVoiceProvider(services: services).transcribe(.init(audioData: bytes)); XCTFail("Expected no audio") }
            catch VoiceProviderError.noAudioData { }
            XCTAssertTrue(fixture.requests.isEmpty)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path), [])
        }
    }

    func testRealAssetValidationAcceptsSyntheticWAV() async throws {
        let fixture = NativeRecognitionFixture()
        let url = fixture.directory.appendingPathComponent("valid.wav")
        try audio.write(to: url)
        let valid = await NativeSpeechAudioValidation.hasPlayableTrack(url)
        XCTAssertTrue(valid)
    }

    func testUnwritableTemporaryPathFailsBeforeSpeech() async {
        let fixture = NativeRecognitionFixture()
        var services = fixture.services
        services.temporaryDirectory = fixture.directory.appendingPathComponent("missing/parent")
        do { _ = try await SystemVoiceProvider(services: services).transcribe(.init(audioData: audio)); XCTFail("Expected write failure") }
        catch VoiceProviderError.parseError { }
        catch { XCTFail("Unexpected \(error)") }
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testOnDeviceSelectionAndPromptReachRecognizer() async throws {
        for support in [false, true] {
            for requested in [nil, false, true] as [Bool?] {
                let fixture = NativeRecognitionFixture()
                fixture.onDevice = support
                _ = try await SystemVoiceProvider(services: fixture.services).transcribe(.init(audioData: audio, prompt: "Senko", onDeviceRecognition: requested))
                let input = try XCTUnwrap(fixture.requests.first)
                XCTAssertEqual(input.onDevice, (requested ?? support) && support)
                XCTAssertEqual(input.prompt, "Senko")
                XCTAssertFalse(FileManager.default.fileExists(atPath: input.url.path))
                XCTAssertEqual(fixture.cancelCount, 1)
                XCTAssertEqual(fixture.timerCancelCount, 1)
                XCTAssertEqual(fixture.delays, [8])
            }
        }
    }

    func testFinalResultWinsAndSynchronousCompletionCancelsLateHandle() async throws {
        let fixture = NativeRecognitionFixture()
        fixture.onStart = { _, reply in
            reply(.transcript("first", final: true))
            reply(.transcript("late", final: true))
            reply(.failure("late error"))
        }
        let result = try await SystemVoiceProvider(services: fixture.services).transcribe(.init(audioData: audio))
        XCTAssertEqual(result.text, "first")
        XCTAssertEqual(fixture.cancelCount, 1)
        XCTAssertEqual(fixture.timerCancelCount, 1)
    }

    func testErrorSalvagesLastNonemptyPartial() async throws {
        let fixture = NativeRecognitionFixture()
        fixture.onStart = { _, reply in
            reply(.transcript("partial", final: false))
            reply(.transcript("", final: false))
            reply(.failure("offline"))
        }
        let result = try await SystemVoiceProvider(services: fixture.services).transcribe(.init(audioData: audio))
        XCTAssertEqual(result.text, "partial")
    }

    func testErrorWithoutPartialRemainsFailure() async {
        let fixture = NativeRecognitionFixture()
        fixture.onStart = { _, reply in reply(.failure("fixture error")) }
        do { _ = try await SystemVoiceProvider(services: fixture.services).transcribe(.init(audioData: audio)); XCTFail("Expected error") }
        catch VoiceProviderError.parseError(let message) { XCTAssertEqual(message, "fixture error") }
        catch { XCTFail("Unexpected \(error)") }
        XCTAssertEqual(fixture.cancelCount, 1)
    }

    func testWatchdogReturnsPartialOrEmptyAndCancelsRecognition() async throws {
        for text in ["partial", ""] {
            let fixture = NativeRecognitionFixture()
            fixture.onStart = { [fixture] _, reply in
                if !text.isEmpty { reply(.transcript(text, final: false)) }
                fixture.timeout()
            }
            let result = try await SystemVoiceProvider(services: fixture.services).transcribe(.init(audioData: audio))
            XCTAssertEqual(result.text, text)
            XCTAssertEqual(fixture.cancelCount, 1)
            XCTAssertEqual(fixture.timerCancelCount, 1)
            fixture.onStart = { _, _ in }
        }
    }

    func testRecognitionCancellationCleansFileAndIgnoresLateCallback() async throws {
        let fixture = NativeRecognitionFixture()
        let started = expectation(description: "Recognition started")
        fixture.onStart = { _, _ in started.fulfill() }
        let provider = SystemVoiceProvider(services: fixture.services)
        let task = Task { try await provider.transcribe(.init(audioData: audio)) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        fixture.reply?(.transcript("too late", final: true))
        XCTAssertEqual(fixture.cancelCount, 1)
        XCTAssertEqual(fixture.timerCancelCount, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path), [])
    }

    func testTwoBuffersProduceOneCanonicalMonoWAV() throws {
        let result = try NativeSpeechWAV.encode([pcm(frames: 100, value: 0.25), pcm(frames: 100, value: -0.5)])
        XCTAssertEqual(result.count, 444)
        XCTAssertEqual(String(decoding: result.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: result[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(word(result, 4, 4), 436)
        XCTAssertEqual(word(result, 16, 4), 16)
        XCTAssertEqual(word(result, 20, 2), 1)
        XCTAssertEqual(word(result, 22, 2), 1)
        XCTAssertEqual(word(result, 24, 4), 22050)
        XCTAssertEqual(word(result, 28, 4), 44100)
        XCTAssertEqual(word(result, 32, 2), 2)
        XCTAssertEqual(word(result, 34, 2), 16)
        XCTAssertEqual(String(decoding: result[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(word(result, 40, 4), 400)
        XCTAssertEqual(Int(Int16(bitPattern: UInt16(word(result, 44, 2)))), 8192, accuracy: 1)
        XCTAssertEqual(Int(Int16(bitPattern: UInt16(word(result, 244, 2)))), -16384, accuracy: 1)
    }

    func testStereoAndLargeBuffersKeepChannelsAndAllFrames() throws {
        let result = try NativeSpeechWAV.encode([pcm(frames: 10000, rate: 48000, channels: 2, value: 0.25)])
        XCTAssertEqual(word(result, 22, 2), 2)
        XCTAssertEqual(word(result, 24, 4), 48000)
        XCTAssertEqual(word(result, 28, 4), 192000)
        XCTAssertEqual(word(result, 32, 2), 4)
        XCTAssertEqual(word(result, 40, 4), 40000)
        XCTAssertEqual(result.count, 40044)
    }

    func testConversionRejectsEmptyMixedFormatsAndCancellation() {
        XCTAssertThrowsError(try NativeSpeechWAV.encode([]))
        XCTAssertThrowsError(try NativeSpeechWAV.encode([pcm(frames: 10), pcm(frames: 10, rate: 48000)]))
        XCTAssertThrowsError(try NativeSpeechWAV.encode([pcm(frames: 10)], cancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testSynthesisCopiesCallbackAudioAndIgnoresPostSentinelFrames() async throws {
        let fixture = NativeSynthesisFixture()
        fixture.onWrite = { _, callback in
            let buffer = Self.makePCM(frames: 100, value: 0.25)
            callback(buffer)
            buffer.floatChannelData![0].initialize(repeating: -0.5, count: 100)
            callback(Self.makePCM(frames: 0))
            callback(Self.makePCM(frames: 100))
            callback(Self.makePCM(frames: 0))
        }
        let result = try await fixture.provider().synthesize(.init(input: "hello"))
        XCTAssertEqual(result.count, 244)
        XCTAssertEqual(Int(Int16(bitPattern: UInt16(word(result, 44, 2)))), 8192, accuracy: 1)
        await Task.yield()
        XCTAssertEqual(fixture.stops, 1)
    }

    func testSynthesisRateBoundsAndPreferences() async throws {
        let defaults = UserDefaults.standard
        let pitch = defaults.object(forKey: "speechPitch"), volume = defaults.object(forKey: "speechVolume")
        defer { defaults.set(pitch, forKey: "speechPitch"); defaults.set(volume, forKey: "speechVolume") }
        defaults.set(1.3, forKey: "speechPitch"); defaults.set(0.7, forKey: "speechVolume")
        for (speed, expected): (Float?, Float) in [(nil, 0.25), (0, 0.0625), (2, 0.5), (8, 1), (.infinity, 1), (-.infinity, 0.0625), (.nan, 0.25)] {
            let fixture = NativeSynthesisFixture()
            _ = try await fixture.provider().synthesize(.init(input: "hello", speed: speed))
            let params = try XCTUnwrap(fixture.parameters)
            XCTAssertEqual(params.0, "hello")
            XCTAssertEqual(params.1, expected * AVSpeechUtteranceMaximumSpeechRate, accuracy: 0.000001)
            XCTAssertEqual(params.2, 1.3, accuracy: 0.000001)
            XCTAssertEqual(params.3, 0.7, accuracy: 0.000001)
        }
    }

    func testEmptySynthesisFailsAndStopsRenderer() async {
        let fixture = NativeSynthesisFixture()
        fixture.onWrite = { _, callback in callback(Self.makePCM(frames: 0)) }
        do { _ = try await fixture.provider().synthesize(.init(input: "hello")); XCTFail("Expected empty audio error") }
        catch VoiceProviderError.parseError { }
        catch { XCTFail("Unexpected \(error)") }
        await Task.yield()
        XCTAssertEqual(fixture.stops, 1)
    }

    func testSynthesisCancellationStopsAndDiscardsLateAudio() async {
        let fixture = NativeSynthesisFixture()
        let started = expectation(description: "Synthesis started")
        fixture.onWrite = { _, _ in started.fulfill() }
        let provider = fixture.provider()
        let task = Task { try await provider.synthesize(.init(input: "hello")) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        fixture.callback?(pcm(frames: 10))
        fixture.callback?(pcm(frames: 0))
        await Task.yield()
        XCTAssertEqual(fixture.stops, 1)
    }

    func testCompletionRaceResumesOnceAndCancelsLateResourceOnce() async throws {
        let operation = NativeSpeechOperation<Int>()
        let count = LockedCount()
        let value: Int = try await withCheckedThrowingContinuation { continuation in
            operation.attach(continuation)
            DispatchQueue.concurrentPerform(iterations: 50) { operation.finish(.success($0)) }
            let token = NativeSpeechCancellation { count.increment() }
            operation.retain(token)
            token.cancel()
        }
        XCTAssertTrue((0..<50).contains(value))
        XCTAssertEqual(count.value, 1)
    }

    private func pcm(frames: Int, rate: Double = 22050, channels: AVAudioChannelCount = 1, value: Float = 0) -> AVAudioPCMBuffer {
        Self.makePCM(frames: frames, rate: rate, channels: channels, value: value)
    }
    nonisolated static func makePCM(frames: Int, rate: Double = 22050, channels: AVAudioChannelCount = 1, value: Float = 0) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, frames)))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<Int(channels) { buffer.floatChannelData![channel].initialize(repeating: value, count: frames) }
        return buffer
    }
    private func word(_ data: Data, _ offset: Int, _ count: Int) -> UInt32 {
        (0..<count).reduce(0) { $0 | UInt32(data[offset + $1]) << ($1 * 8) }
    }
}

private final class LockedCount: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0
    var value: Int { lock.withLock { storage } }
    func increment() { lock.withLock { storage += 1 } }
}

private final class NativeRecognitionFixture: @unchecked Sendable {
    let directory: URL
    var authorized = true
    var available = true
    var onDevice = true
    var onStart: @Sendable (NativeSpeechRecognitionRequest, @escaping @Sendable (NativeSpeechRecognitionEvent) -> Void) -> Void = { _, reply in reply(.transcript("fixture", final: true)) }
    private let lock = NSLock()
    private var localeStorage: [String] = []
    private var requestStorage: [NativeSpeechRecognitionRequest] = []
    private var delayStorage: [TimeInterval] = []
    private var replyStorage: (@Sendable (NativeSpeechRecognitionEvent) -> Void)?
    private var timeoutStorage: (@Sendable () -> Void)?
    private let cancels = LockedCount(), timerCancels = LockedCount()
    var madeLocales: [String] { lock.withLock { localeStorage } }
    var requests: [NativeSpeechRecognitionRequest] { lock.withLock { requestStorage } }
    var delays: [TimeInterval] { lock.withLock { delayStorage } }
    var reply: (@Sendable (NativeSpeechRecognitionEvent) -> Void)? { lock.withLock { replyStorage } }
    var cancelCount: Int { cancels.value }
    var timerCancelCount: Int { timerCancels.value }
    init() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("native-speech-tests-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
    func timeout() { lock.withLock { timeoutStorage }?() }
    var services: NativeSpeechServices {
        NativeSpeechServices(authorizationStatus: { [self] in authorized ? .authorized : .denied },
            supportedLocales: { ["en-US", "zh-CN", "ja-JP"].map(Locale.init(identifier:)) },
            makeRecognizer: { [self] locale in
                lock.withLock { localeStorage.append(locale.identifier) }
                return NativeSpeechRecognizer(isAvailable: { [self] in available }, supportsOnDevice: { [self] in onDevice }, start: { [self] input, callback in
                    lock.withLock { requestStorage.append(input); replyStorage = callback }
                    onStart(input, callback)
                    return NativeSpeechCancellation { [cancels] in cancels.increment() }
                })
            }, validateAudio: { _ in true }, schedule: { [self] delay, callback in
                lock.withLock { delayStorage.append(delay); timeoutStorage = callback }
                return NativeSpeechCancellation { [timerCancels] in timerCancels.increment() }
            }, makeSynthesizer: { fatalError("Unexpected synthesizer") }, temporaryDirectory: directory)
    }
}

@MainActor
private final class NativeSynthesisFixture {
    var stops = 0
    var parameters: (String, Float, Float, Float)?
    var callback: (@Sendable (AVAudioBuffer) -> Void)?
    var onWrite: (AVSpeechUtterance, @escaping @Sendable (AVAudioBuffer) -> Void) -> Void = { _, callback in
        callback(NativeSpeechTests.makePCM(frames: 100))
        callback(NativeSpeechTests.makePCM(frames: 0))
    }
    func provider() -> SystemVoiceProvider {
        var services = NativeSpeechServices.live
        services.makeSynthesizer = { [self] in
            NativeSpeechSynthesizer(write: { [self] utterance, callback in
                self.callback = callback
                parameters = (utterance.speechString, utterance.rate, utterance.pitchMultiplier, utterance.volume)
                onWrite(utterance, callback)
            }, stop: { [self] in stops += 1 })
        }
        return SystemVoiceProvider(services: services)
    }
}
