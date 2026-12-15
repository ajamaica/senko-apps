import AVFoundation
import Foundation
import RealTimeCutVADLibrary

enum SegmentEndReason { case silenceDetected, maxLengthReached, manualFlush }
protocol VoiceActivityDelegate: AnyObject {
    func voiceActivityDidStart()
    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason)
    func voiceActivityDidUpdate(pcmData: Data)
    func voiceActivityDidCapture(pcmData: Data, sampleRate: Double)
    func voiceActivityInterrupted()
}
extension VoiceActivityDelegate {
    func voiceActivityDidCapture(pcmData: Data, sampleRate: Double) {}
    func voiceActivityInterrupted() {}
}

final class VoiceActivityDetector: NSObject, VADDelegate {
    struct Configuration {
        var startProbability: Float = 0.5
        var endProbability: Float = 0.5
        var voiceStartTrueRatio: Float = 0.5
        var voiceEndFalseRatio: Float = 0.95
        var voiceStartFrameCount: Int32 = 10
        var voiceEndFrameCount: Int32 = 156
    }
    enum MicrophonePermission { case granted, denied, undetermined }
    weak var delegate: (any VoiceActivityDelegate)?
    var conversationalCapture: Bool { get { serial { conversation } } set { serial { conversation = newValue } } }
    var maxSegmentSeconds: Double { get { serial { maximum } } set { serial { maximum = newValue.isFinite && newValue > 0 ? newValue : 60 } } }
    var isRunning: Bool { epoch.status.running }
    var isSpeaking: Bool { epoch.status.speaking }
    var runningDuration: TimeInterval {
        let status = epoch.status
        return status.running ? max(0, ProcessInfo.processInfo.systemUptime - status.beganAt) : 0
    }

    private let configuration: Configuration
    private let queue = DispatchQueue(label: "com.usesenko.voice.capture", qos: .userInteractive)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let epoch = CaptureEpoch()
    // Everything below through bridge is owned by queue.
    private var conversation = false
    private var maximum: Double = 60
    private var running = false
    private var generation: UInt64 = 0
    private var segments = CaptureSegments()
    private var gain = CaptureGain()
    private var vad: VADWrapper?
    private var bridge: CaptureVADBridge?
    #if DEBUG
    private var recording: [Float] = []
    private var truncated = false
    private var recordingID = ""
    var currentSessionId: String? { serial { recordingID.isEmpty ? nil : recordingID } }
    #endif
    // Hardware and lifecycle methods are restricted to the main actor.
    private var engine: AVAudioEngine?
    private var observers: [NSObjectProtocol] = []
    private var interrupted = false
    private var ownsSession = false

    init(configuration: VoiceActivityDetector.Configuration = Configuration()) {
        self.configuration = configuration
        super.init()
        queue.setSpecific(key: queueKey, value: true)
    }

    private func serial<T>(_ action: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return action() }
        return queue.sync(execute: action)
    }

    func start() throws {
        try MainActor.assumeIsolated {
            guard !isRunning else { return }
            do {
                try prepareEngine(preservingAudio: false)
                serial {
                    running = true
                    epoch.begin(at: ProcessInfo.processInfo.systemUptime)
                    #if DEBUG
                    VoiceInputCapture.shared.beginSession(id: recordingID)
                    #endif
                }
                interrupted = false
                observeSession()
            } catch {
                stopOnMain()
                throw error
            }
        }
    }
    func stop() { MainActor.assumeIsolated { stopOnMain() } }

    func flush() {
        let audio: Data? = serial {
            let samples = segments.end()
            epoch.setSpeaking(false, token: generation)
            guard Double(samples.count) >= segments.rate * 0.2 else { return nil }
            return CapturePCM.wav(samples, rate: segments.rate)
        }
        if let audio { deliverManual(audio) }
    }
    @discardableResult
    func flushRawFallback() -> Bool {
        let audio: Data? = serial {
            let samples = segments.raw.take()
            segments.horizon = 0
            guard Double(samples.count) >= segments.rate * 0.5 else { return nil }
            return CapturePCM.wav(samples, rate: segments.rate)
        }
        guard let audio else { return false }
        deliverManual(audio)
        return true
    }
    private func deliverManual(_ audio: Data) {
        // A caller may flush and immediately stop. Commit its explicit flush before
        // stop invalidates queued live callbacks, so the final words are retained.
        if Thread.isMainThread { delegate?.voiceActivityDidEnd(audioData: audio, reason: .manualFlush) }
        else { DispatchQueue.main.async { [weak self] in self?.delegate?.voiceActivityDidEnd(audioData: audio, reason: .manualFlush) } }
    }

    @MainActor private func prepareEngine(preservingAudio: Bool) throws {
        BackgroundKeepAliveManager.shared.suspendSilentAudioForMedia(caller: "voice capture")
        ownsSession = true
        _ = AudioSessionCoordinator.shared.beginAndWait(.capture)
        let hardware = AVAudioEngine()
        engine = hardware
        let format = hardware.inputNode.inputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate.isFinite, format.sampleRate > 0 else {
            throw VoiceProviderError.unsupported(AppLocalized("The microphone is unavailable. Try recording again."))
        }
        if preservingAudio && serial({ segments.rate != format.sampleRate }) {
            throw VoiceProviderError.unsupported(AppLocalized("The microphone changed format. Start a new recording."))
        }
        guard let detector = VADWrapper() else { throw VoiceProviderError.unsupported(AppLocalized("Voice detection could not start. Try recording again.")) }
        let nextGeneration = epoch.advance()
        let token: UInt64 = serial {
            generation = nextGeneration
            gain = CaptureGain()
            if !preservingAudio {
                segments = CaptureSegments()
                #if DEBUG
                recording = []; truncated = false; recordingID = UUID().uuidString
                #endif
            }
            segments.rate = format.sampleRate
            detector.setSileroModel(.v5)
            let rate: SL
            switch Int(format.sampleRate) { case 8000: rate = .SAMPLERATE_8; case 16000: rate = .SAMPLERATE_16; case 24000: rate = .SAMPLERATE_24; default: rate = .SAMPLERATE_48 }
            detector.setSamplerate(rate)
            detector.setThresholdWithVadStartDetectionProbability(
                configuration.startProbability,
                vadEndDetectionProbability: configuration.endProbability,
                voiceStartVadTrueRatio: configuration.voiceStartTrueRatio,
                voiceEndVadFalseRatio: configuration.voiceEndFalseRatio,
                voiceStartFrameCount: configuration.voiceStartFrameCount,
                voiceEndFrameCount: conversation ? 47 : configuration.voiceEndFrameCount)
            let token = generation
            let delegate = CaptureVADBridge { [weak self] event in self?.receive(event, token: token) }
            bridge = delegate
            detector.delegate = delegate
            vad = detector
            return token
        }
        let tap: AVAudioNodeTapBlock = { [weak self] buffer, _ in
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            let rate = buffer.format.sampleRate
            self?.queue.async { [weak self] in self?.process(samples, rate: rate, token: token) }
        }
        var exception: NSString?
        var attached = SenkoCatchObjCException({ hardware.inputNode.installTap(onBus: 0, bufferSize: 512, format: format, block: tap) }, &exception)
        if !attached { attached = SenkoCatchObjCException({ hardware.inputNode.installTap(onBus: 0, bufferSize: 512, format: nil, block: tap) }, &exception) }
        guard attached else { throw VoiceProviderError.unsupported(AppLocalized("The microphone is unavailable. Try recording again.")) }
        hardware.prepare()
        var failure: Error?
        let started = SenkoCatchObjCException({ do { try hardware.start() } catch { failure = error } }, &exception)
        if let failure { throw failure }
        guard started else { throw VoiceProviderError.unsupported(AppLocalized("Voice detection could not start. Try recording again.")) }
    }

    private func process(_ samples: [Float], rate: Double, token: UInt64) {
        guard running, generation == token, epoch.matches(token) else { return }
        let processed = gain.process(samples, speaking: segments.speaking)
        let pcm = CapturePCM.bytes(processed)
        deliver(token: token) { $0.voiceActivityDidUpdate(pcmData: pcm); $0.voiceActivityDidCapture(pcmData: pcm, sampleRate: rate) }
        #if DEBUG
        let remaining = max(0, Int(segments.rate * 600) - recording.count)
        recording.append(contentsOf: processed.prefix(remaining))
        if processed.count > remaining { truncated = true }
        #endif
        if let completed = segments.append(processed, maximumSeconds: maximum) { emit(completed, reason: .maxLengthReached, token: token) }
        processed.withUnsafeBufferPointer { vad?.processAudioData(withBuffer: $0.baseAddress, count: UInt($0.count)) }
    }

    private func receive(_ event: CaptureVADEvent, token: UInt64) {
        serial {
            guard running, token == generation, epoch.matches(token) else { return }
            switch event {
            case .start:
                segments.begin()
                epoch.setSpeaking(true, token: token)
                deliver(token: token) { $0.voiceActivityDidStart() }
            case .end(let fallback):
                let samples = segments.end()
                epoch.setSpeaking(false, token: token)
                let audio = samples.isEmpty ? fallback : CapturePCM.wav(samples, rate: segments.rate)
                deliver(token: token) { $0.voiceActivityDidEnd(audioData: audio, reason: .silenceDetected) }
            case .update(let pcm): deliver(token: token) { $0.voiceActivityDidUpdate(pcmData: pcm) }
            }
        }
    }
    func voiceStarted() { receive(.start, token: serial { generation }) }
    func voiceEnded(withWavData wavData: Data!) { receive(.end(wavData ?? Data()), token: serial { generation }) }
    func voiceDidContinue(withPCMFloat pcmFloatData: Data!) { receive(.update(pcmFloatData ?? Data()), token: serial { generation }) }
    private func emit(_ samples: [Float], reason: SegmentEndReason, token: UInt64) {
        let wav = CapturePCM.wav(samples, rate: segments.rate)
        deliver(token: token) { $0.voiceActivityDidEnd(audioData: wav, reason: reason) }
    }
    private func deliver(token: UInt64, _ action: @escaping (any VoiceActivityDelegate) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.epoch.matches(token), let delegate = self.delegate else { return }
            action(delegate)
        }
    }

    @MainActor private func tearDownEngine() {
        // Fence queued frames before touching hardware. No capture callback waits on main.
        let invalidated = epoch.advance()
        serial { generation = invalidated; vad = nil; bridge = nil }
        if let engine {
            engine.stop()
            var reason: NSString?
            _ = SenkoCatchObjCException({ engine.inputNode.removeTap(onBus: 0) }, &reason)
        }
        engine = nil
    }
    @MainActor private func stopOnMain() {
        epoch.end()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        tearDownEngine()
        interrupted = false
        serial {
            running = false
            #if DEBUG
            let recordingRate = segments.rate
            #endif
            segments = CaptureSegments()
            #if DEBUG
            let samples = recording, id = recordingID, wasTruncated = truncated
            recording = []; recordingID = ""
            if !samples.isEmpty {
                publishRecording(samples, rate: recordingRate, id: id, truncated: wasTruncated)
            }
            #endif
        }
        if ownsSession {
            ownsSession = false
            AudioSessionCoordinator.shared.end(.capture)
            BackgroundKeepAliveManager.shared.resumeSilentAudioForMedia(caller: "voice capture")
        }
    }
    #if DEBUG
    private func publishRecording(_ samples: [Float], rate: Double, id: String, truncated: Bool) {
        DispatchQueue.global(qos: .utility).async {
            VoiceInputCapture.shared.attachFullSessionAudio(sessionId: id, audioData: CapturePCM.wav(samples, rate: rate),
                durationSeconds: Double(samples.count) / rate, truncated: truncated)
        }
    }
    #endif

    @MainActor private func observeSession() {
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                let route = note.name == AVAudioSession.routeChangeNotification
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    if route {
                        if self.engine?.isRunning != true { self.resumeAfterInterruption() }
                    } else if type == AVAudioSession.InterruptionType.began.rawValue {
                        guard self.engine?.isRunning != true else { return }
                        self.interrupted = true
                        self.tearDownEngine()
                    } else if type == AVAudioSession.InterruptionType.ended.rawValue && self.interrupted { self.resumeAfterInterruption() }
                }
            })
        }
    }
    @MainActor private func resumeAfterInterruption() {
        tearDownEngine()
        do { try prepareEngine(preservingAudio: true); interrupted = false }
        catch { stopOnMain(); delegate?.voiceActivityInterrupted() }
    }

    static var microphonePermission: MicrophonePermission {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission { case .granted: return .granted; case .denied: return .denied; default: return .undetermined }
        }
        switch AVAudioSession.sharedInstance().recordPermission { case .granted: return .granted; case .denied: return .denied; default: return .undetermined }
    }
    static func requestMicrophonePermission() async -> Bool {
        if #available(iOS 17.0, *) { return await AVAudioApplication.requestRecordPermission() }
        return await withCheckedContinuation { continuation in AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) } }
    }
}

private enum CaptureVADEvent { case start, end(Data), update(Data) }
private final class CaptureVADBridge: NSObject, VADDelegate {
    let callback: (CaptureVADEvent) -> Void
    init(_ callback: @escaping (CaptureVADEvent) -> Void) { self.callback = callback }
    func voiceStarted() { callback(.start) }
    func voiceEnded(withWavData wavData: Data!) { callback(.end(wavData ?? Data())) }
    func voiceDidContinue(withPCMFloat pcmFloatData: Data!) { callback(.update(pcmFloatData ?? Data())) }
}

/// Invalidate before waiting for the inference queue so buffered tap work is
/// discarded immediately instead of making stop drain a backlog of inference.
private final class CaptureEpoch {
    private let lock = NSLock()
    private var value: UInt64 = 0
    private var running = false
    private var speaking = false
    private var beganAt: TimeInterval = 0

    // UI lifecycle decisions never queue behind signal processing or inference.
    var status: (running: Bool, speaking: Bool, beganAt: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        return (running, speaking, beganAt)
    }
    func begin(at time: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        running = true; speaking = false; beganAt = time
    }
    func end() {
        lock.lock(); defer { lock.unlock() }
        running = false; speaking = false
    }
    func setSpeaking(_ speaking: Bool, token: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if running && value == token { self.speaking = speaking }
    }
    func advance() -> UInt64 { lock.lock(); defer { lock.unlock() }; value &+= 1; return value }
    func matches(_ candidate: UInt64) -> Bool { lock.lock(); defer { lock.unlock() }; return running && value == candidate }
}
