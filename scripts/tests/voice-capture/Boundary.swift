import Foundation
import AVFoundation

func AppLocalized(_ key: String, comment: String = "") -> String { key }
enum VoiceProviderError: Error { case unsupported(String), noAudioData, parseError(String) }
enum VoiceLog { static func log(_ message: String) {} }
@MainActor final class VoiceOutputPlayer {
    static let shared = VoiceOutputPlayer()
    var isPlaying = false
    var isPaused = false
    var hasPendingAudio = false
    var isSynthesizing = false
    var pauses = 0, resumes = 0, stops = 0
    func pause() { pauses += 1; isPaused = true; isPlaying = false }
    func resume() { resumes += 1; isPaused = false; isPlaying = true }
    func stopAll() { stops += 1; isPlaying = false; isPaused = false }
}
@MainActor final class BackgroundKeepAliveManager {
    static let shared = BackgroundKeepAliveManager()
    var suspensions = 0, resumptions = 0
    func suspendSilentAudioForMedia(caller: String) { suspensions += 1 }
    func resumeSilentAudioForMedia(caller: String) { resumptions += 1 }
}
final class VoiceInputCapture {
    static let shared = VoiceInputCapture()
    private let lock = NSLock()
    private var audio: [String: Data] = [:]
    func beginSession(id: String) {}
    func attachFullSessionAudio(sessionId: String, audioData: Data, durationSeconds: Double, truncated: Bool) { lock.withLock { audio[sessionId] = audioData } }
    func recording(_ id: String) -> Data? { lock.withLock { audio[id] } }
}
#if !os(iOS)
enum CaptureExceptionFixture { static var results: [Bool] = [] }
func SenkoCatchObjCException(_ block: () -> Void, _ reason: UnsafeMutablePointer<NSString?>?) -> Bool {
    let success = CaptureExceptionFixture.results.isEmpty ? true : CaptureExceptionFixture.results.removeFirst()
    if success { block() } else { reason?.pointee = "fixture exception" }
    return success
}
final class AVAudioEngine {
    static var latest: AVAudioEngine?
    static var failsStart = false
    let inputNode = CaptureInputNode()
    var isRunning = false
    init() { Self.latest = self }
    func prepare() {}
    func start() throws { if Self.failsStart { throw NSError(domain: "fixture", code: 1) }; isRunning = true }
    func stop() { isRunning = false }
    func reset() {}
}
final class CaptureInputNode {
    static var rate: Double = 48000
    private var callback: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?
    var hasTap: Bool { callback != nil }
    var savedTap: ((AVAudioPCMBuffer, AVAudioTime) -> Void)? { callback }
    func inputFormat(forBus: AVAudioNodeBus) -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1)! }
    func outputFormat(forBus: AVAudioNodeBus) -> AVAudioFormat { inputFormat(forBus: forBus) }
    func installTap(onBus: AVAudioNodeBus, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) { callback = block }
    func removeTap(onBus: AVAudioNodeBus) { callback = nil }
    func send(_ samples: [Float]) {
        let format = inputFormat(forBus: 0)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let deliver = callback
        DispatchQueue.global(qos: .userInteractive).async { deliver?(buffer, AVAudioTime(sampleTime: 0, atRate: format.sampleRate)) }
    }
}
final class AVAudioApplication {
    static let shared = AVAudioApplication()
    var recordPermission = AVAudioSession.RecordPermission.granted
    static func requestRecordPermission() async -> Bool { true }
    static func requestRecordPermission(completionHandler: @escaping (Bool) -> Void) { completionHandler(true) }
}
final class AVAudioSession {
    struct Category: RawRepresentable, Equatable { let rawValue: String; static let record = Self(rawValue: "record"), playback = Self(rawValue: "playback"), playAndRecord = Self(rawValue: "playAndRecord"), ambient = Self(rawValue: "ambient") }
    struct Mode: RawRepresentable, Equatable { let rawValue: String; static let `default` = Self(rawValue: "default"), measurement = Self(rawValue: "measurement"), spokenAudio = Self(rawValue: "spokenAudio") }
    struct CategoryOptions: OptionSet { let rawValue: UInt; static let duckOthers = Self(rawValue: 2), mixWithOthers = Self(rawValue: 1) }
    struct SetActiveOptions: OptionSet { let rawValue: UInt; static let notifyOthersOnDeactivation = Self(rawValue: 1) }
    enum RecordPermission { case granted, denied, undetermined }
    enum InterruptionType: UInt { case ended, began }
    struct InterruptionOptions: OptionSet { let rawValue: UInt; static let shouldResume = Self(rawValue: 1) }
    enum SilenceSecondaryAudioHintType: UInt { case end, begin }
    enum RouteChangeReason: UInt { case unknown, newDeviceAvailable, oldDeviceUnavailable, categoryChange, override, wakeFromSleep, noSuitableRouteForCategory, routeConfigurationChange }
    static let interruptionNotification = Notification.Name("session.interrupt")
    static let routeChangeNotification = Notification.Name("session.route")
    static let silenceSecondaryAudioHintNotification = Notification.Name("session.silence")
    private static let instance = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { instance }
    var category = Category.ambient, mode = Mode.default, categoryOptions: CategoryOptions = []
    var secondaryAudioShouldBeSilencedHint = false
    var recordPermission = RecordPermission.granted
    var sampleRate: Double = 48000
    var calls: [String] = []
    func setCategory(_ category: Category, mode: Mode, options: CategoryOptions) throws { self.category = category; self.mode = mode; categoryOptions = options; calls.append("category:" + category.rawValue + ":" + mode.rawValue + ":" + String(options.rawValue)) }
    func setActive(_ active: Bool, options: SetActiveOptions = []) throws { calls.append("active:" + String(active)) }
    func requestRecordPermission(_ reply: @escaping (Bool) -> Void) { reply(true) }
}
let AVAudioSessionInterruptionTypeKey = "interruptionType"
let AVAudioSessionInterruptionOptionKey = "interruptionOptions"
let AVAudioSessionRouteChangeReasonKey = "routeReason"
let AVAudioSessionSilenceSecondaryAudioHintTypeKey = "silenceType"
#endif
