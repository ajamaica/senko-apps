import AVFoundation
import CoreAudio
import Combine
import Observation
import QuartzCore
import UIKit
import SenkoVideos

/// The editor's preview player. FilmCraft renders ahead of the playhead from a snapshot of the
/// project on its own threads (SV_PLAY); this host only pulls. The audio render block hands out
/// samples with `sv_play_audio`, which is the clock, and a display link copies the frame at that
/// clock with `sv_play_video`. Playback pauses on App Lock, interruptions and the output device
/// going away, and never resumes by itself.
@MainActor @Observable final class VideoPlayback {
    enum Phase: Equatable { case idle, preparing(progress: Double), playing, stalled(progress: Double), ended, failed(String) }
    private(set) var phase: Phase = .idle
    /// The latest displayed frame; kept after a stop until the model's still preview replaces it.
    private(set) var frameImage: CGImage?
    /// The frame being heard: the engine's clock less the audio output latency.
    private(set) var clockFrame: Int64 = 0
    private(set) var readyRange: ClosedRange<Int64>?
    private(set) var maxEdge = VideoPlayback.previewEdge
    /// DEBUG stats: render speed (× real time) and whether a timer stands in for the audio clock.
    private(set) var renderRate: Double = 0
    private(set) var timerClock = false
    var gpu = false
    /// Playback stopped by itself (App Lock, interruption, route loss, end, failure) at this frame.
    @ObservationIgnored var onStop: (@MainActor (Int64) -> Void)?
    var isActive: Bool { switch phase { case .preparing, .playing, .stalled: true; default: false } }
    /// Preparing or stalled: how much of the start-up buffer is ready (0...1); nil otherwise.
    var waitingProgress: Double? { switch phase { case .preparing(let progress), .stalled(let progress): min(1, max(0, progress)); default: nil } }

    static let previewEdge = 640
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    /// Samples per `sv_play_audio` call, and the interleaved scratch buffer's size in frames.
    nonisolated private static let chunk = 4096
    private let worker: VideosWorker
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var player: UInt64 = 0
    @ObservationIgnored private var startFrame: Int64 = 0
    @ObservationIgnored private var fps = 30.0
    @ObservationIgnored private var sampleRate = 48_000.0
    @ObservationIgnored private var latencyFrames: Int64 = 0
    @ObservationIgnored private var buffer: UnsafeMutablePointer<UInt8>?
    @ObservationIgnored private var capacity = 0
    /// Frames copied ahead of what is audible (the output latency), oldest first.
    @ObservationIgnored private var queued: [(frame: Int64, image: CGImage)] = []
    /// The running audio engine; readable for tests (configuration-change notifications name it).
    @ObservationIgnored private(set) var engine: AVAudioEngine?
    /// This player asked for the audio session; a stop gives it back.
    @ObservationIgnored private var holdsSession = false
    @ObservationIgnored private var latencyRead: CFTimeInterval = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var scratch: UnsafeMutablePointer<Float>?
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private var owedSamples = 0.0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lockObserver: AnyCancellable?

    init(worker: VideosWorker, lock: SessionLockStore? = nil) {
        self.worker = worker
        lockObserver = (lock ?? .shared).$appIsLocked.filter { $0 }.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupt() }
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began
                MainActor.assumeIsolated { if began { self?.interrupt() } }
            },
            // iOS 27's replacement for "interruption began"; its resumption recommendation is
            // ignored on purpose (playback never resumes by itself). Our own deactivation after a
            // stop (source .app) is not an interruption.
            center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] note in
                let ours = (note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext)?.source == .app
                MainActor.assumeIsolated { if !ours { self?.interrupt() } }
            },
            // The device that was playing went away: pause. Any other route change (headphones
            // plugged in, AirPods connecting) keeps playing with the new output latency.
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let lost = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init) == .oldDeviceUnavailable
                MainActor.assumeIsolated { if lost { self?.interrupt() } else { self?.readLatency() } }
            },
            // The engine stops itself when the hardware format changes (a new output device):
            // rebuild it on the same player and keep playing.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
                let source = note.object as? AVAudioEngine
                MainActor.assumeIsolated { if let self, let source, source === self.engine { self.restartAudio() } }
            },
            center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                Task.detached(priority: .utility) { sv_play_clear_cache() }
            },
        ]
    }

    isolated deinit {
        _ = halt()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Starts the engine's player at `frame` (action 21), then the audio clock and the display link.
    func start(at frame: Int64) async { await launch(begin(at: frame), at: frame) }

    /// The synchronous half of `start`: stops what was playing and shows Preparing at once, so a
    /// second tap right after Play cancels. Returns the token `launch` checks after each await.
    func begin(at frame: Int64) -> Int {
        _ = halt(releasingSession: false)
        startFrame = frame; clockFrame = frame; readyRange = nil; renderRate = 0; timerClock = false
        phase = .preparing(progress: 0)
        return generation
    }

    func launch(_ token: Int, at frame: Int64) async {
        guard token == generation else { return }
        #if DEBUG
        // UI-test seam (`-videosPlaybackSlow YES`): a slow device. Preparing lasts about 30 s with
        // the ring filling, so the waiting UI can be seen and cancelled.
        if UserDefaults.standard.bool(forKey: "videosPlaybackSlow") {
            for step in 1...120 {
                try? await Task.sleep(for: .milliseconds(250))
                guard token == generation else { return }
                phase = .preparing(progress: Double(step) / 130)
            }
        }
        #endif
        let reply: VideoJSON
        do { reply = try await worker.play(frame: frame, maxEdge: Self.previewEdge, gpu: gpu) }
        catch { if token == generation { releaseSession(); phase = .failed(error.localizedDescription) }; return }
        let id = UInt64(bitPattern: reply["player"].int)
        guard token == generation else {
            // Cancelled while the engine was starting.
            if id != 0 { Task.detached(priority: .utility) { sv_play_stop(id) } }
            return
        }
        let width = Int(reply["width"].int), height = Int(reply["height"].int)
        guard id != 0, width > 0, height > 0, reply["sampleRate"].int > 0 else {
            if id != 0 { Task.detached(priority: .utility) { sv_play_stop(id) } }
            releaseSession()
            phase = .failed(AppLocalized("The preview stopped. Try again.")); return
        }
        player = id
        capacity = width * height * 4
        buffer = .allocate(capacity: capacity)
        fps = Double(max(1, reply["rateNum"].int)) / Double(max(1, reply["rateDen"].int))
        sampleRate = reply["sampleRate"].double
        startFrame = reply["startFrame"].int; clockFrame = startFrame
        scratch = .allocate(capacity: Self.chunk * 2)
        holdsSession = true
        let activated = await VideoAudioSession.shared.activate()
        guard token == generation else { return }
        if activated, let engine = makeEngine() { self.engine = engine; readLatency() }
        else {
            // No audio route (or the session was refused): the display link hands out the samples
            // instead, so the clock still runs at the sequence's speed, silently.
            timerClock = true; latencyFrames = 0
        }
        let link = CADisplayLink(target: DisplayTarget(self), selector: #selector(DisplayTarget.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(fps, 30)), maximum: 60, preferred: Float(min(fps, 60)))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTick = CACurrentMediaTime(); owedSamples = 0
        tick()
    }

    /// Stops playback (sv_play_stop off the main thread) and returns the frame to commit.
    func stop() -> Int64 {
        let frame = halt()
        phase = .idle
        return frame
    }

    /// Lets the model's still preview take over the monitor.
    func clearFrame() { if !isActive { frameImage = nil } }

    #if DEBUG
    var stats: String {
        "\(maxEdge) px · \(renderRate.formatted(.number.precision(.fractionLength(1))))× · \(timerClock ? "timer clock" : "audio clock") · \(latencyFrames) frames latency" // l10n-ok: DEBUG stats
    }
    #endif

    private func interrupt() {
        guard isActive else { return }
        let frame = stop()
        onStop?(frame)
    }

    private func finish(_ end: Phase, at frame: Int64) {
        _ = halt()
        clockFrame = frame
        phase = end
        onStop?(frame)
    }

    /// Tears everything down; the audio callbacks stop before the player id is released. Gives the
    /// audio session back (other apps' audio resumes) unless a new start follows at once.
    private func halt(releasingSession: Bool = true) -> Int64 {
        generation &+= 1
        link?.invalidate(); link = nil
        engine?.stop(); engine = nil
        if player != 0 {
            let id = player
            player = 0
            Task.detached(priority: .utility) { sv_play_stop(id) }
        }
        buffer?.deallocate(); buffer = nil; capacity = 0
        scratch?.deallocate(); scratch = nil
        // Queued frames are ahead of the audible one: the monitor keeps the frame at the clock.
        queued = []
        if releasingSession { releaseSession() }
        return clockFrame
    }

    private func releaseSession() {
        guard holdsSession else { return }
        holdsSession = false
        VideoAudioSession.shared.deactivate()
    }

    /// Output latency changes with the route (AirPods add 150-250 ms): re-read on route changes and
    /// about once a second.
    private func readLatency() {
        guard engine != nil, !timerClock else { return }
        let session = AVAudioSession.sharedInstance()
        latencyFrames = Int64(((session.outputLatency + session.ioBufferDuration) * fps).rounded())
        latencyRead = CACurrentMediaTime()
    }

    private func restartAudio() {
        guard isActive, player != 0 else { return }
        // The old engine has stopped (and stop() waits for its render thread) before the new one pulls.
        engine?.stop(); engine = nil
        if let engine = makeEngine() { self.engine = engine; readLatency() } else { interrupt() }
    }

    private func makeEngine() -> AVAudioEngine? {
        guard let scratch, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return nil }
        let engine = AVAudioEngine()
        let source = Self.source(player: player, scratch: scratch, format: format)
        engine.attach(source)
        do {
            try engine.connectNode(source, to: engine.mainMixerNode, format: format)
            engine.prepare()
            try engine.start()
            return engine
        } catch { return nil }
    }

    /// The real-time render block: wait-free C calls into a buffer allocated before the engine
    /// started (freed only after it stopped), then a copy into the two channels. No allocation, no
    /// locks, no actor state.
    nonisolated private static func source(player: UInt64, scratch: UnsafeMutablePointer<Float>, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                for buffer in buffers { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
                return noErr
            }
            var done = 0
            let total = Int(frameCount)
            while done < total {
                let count = min(total - done, chunk)
                _ = sv_play_audio(player, scratch, UInt32(count))
                for i in 0..<count { left[done + i] = scratch[2 * i]; right[done + i] = scratch[2 * i + 1] }
                done += count
            }
            return noErr
        }
    }

    fileprivate func tick() {
        guard player != 0, let buffer else { return }
        if timerClock, let scratch {
            let now = CACurrentMediaTime()
            // A long hitch (debugger, backgrounding) is not owed to the clock.
            owedSamples += min(now - lastTick, 0.25) * sampleRate
            lastTick = now
            while owedSamples >= 1 {
                let count = UInt32(min(owedSamples.rounded(.down), Double(Self.chunk)))
                _ = sv_play_audio(player, scratch, count)
                owedSamples -= Double(count)
            }
        }
        if CACurrentMediaTime() - latencyRead >= 1 { readLatency() }
        var index: Int64 = 0
        let copied = sv_play_video(player, buffer, capacity, &index)
        var status = SvPlayStatus()
        guard copied != -1, sv_play_status(player, &status) == 0 else { interrupt(); return }
        if copied == -2 {
            finish(.failed(AppLocalized("The preview stopped. Try again.")), at: clockFrame); return
        }
        if copied == 1, let image = image(width: Int(status.width), height: Int(status.height)) {
            queued.append((index, image))
        }
        let ended = status.state == 3
        // Monotonic, as on Android: a rising output latency (AirPods connecting) holds the picture
        // instead of stepping it back. Never past the clock.
        let audible = ended ? status.clock_frame
            : min(max(clockFrame, startFrame, status.clock_frame - latencyFrames), max(status.clock_frame, startFrame))
        if let shown = queued.lastIndex(where: { $0.frame <= audible }) ?? (queued.count > 16 ? queued.count - 1 : nil) {
            frameImage = queued[shown].image
            queued.removeFirst(shown + 1)
        }
        if clockFrame != audible { clockFrame = audible }
        let ready = status.ready_to >= status.ready_from ? status.ready_from...status.ready_to : nil
        if readyRange != ready { readyRange = ready }
        if maxEdge != Int(status.max_edge), status.max_edge > 0 { maxEdge = Int(status.max_edge) }
        let rate = Double(status.render_rate)
        if abs(renderRate - rate) >= 0.05 { renderRate = rate }
        let next: Phase
        switch status.state {
        case 0: next = .preparing(progress: Double(status.progress))
        case 1: next = .playing
        case 2: next = .stalled(progress: Double(status.progress))
        case 3: finish(.ended, at: audible); return
        default: finish(.failed(AppLocalized("The preview stopped. Try again.")), at: audible); return
        }
        if phase != next { phase = next }
    }

    /// Copies the opaque RGBA8 frame out of the reused buffer.
    private func image(width: Int, height: Int) -> CGImage? {
        guard let buffer, width > 0, height > 0, width * height * 4 <= capacity,
              let provider = CGDataProvider(data: Data(bytes: buffer, count: width * height * 4) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// CADisplayLink retains its target: this one holds the player weakly.
@MainActor private final class DisplayTarget: NSObject {
    weak var playback: VideoPlayback?
    init(_ playback: VideoPlayback) { self.playback = playback }
    @objc func tick() { playback?.tick() }
}

/// The one owner of AVAudioSession activation for every player. Activation blocks on the audio
/// server, so it runs off the main thread on a serial queue, and a stop's deactivation is skipped
/// when a later Play asked for the session in the meantime.
final class VideoAudioSession: @unchecked Sendable {
    static let shared = VideoAudioSession()
    private let queue = DispatchQueue(label: "com.usesenko.videos.audio-session", qos: .userInitiated)
    private let lock = NSLock()
    private var ticket = 0
    private func next() -> Int { lock.withLock { ticket += 1; return ticket } }
    private func isLatest(_ request: Int) -> Bool { lock.withLock { ticket == request } }
    func activate() async -> Bool {
        _ = next()
        return await withCheckedContinuation { continuation in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                do { try session.setCategory(.playback, mode: .moviePlayback); try session.setActive(true); continuation.resume(returning: true) }
                catch { continuation.resume(returning: false) }
            }
        }
    }
    /// Lets other apps' audio resume. Errors (busy I/O) leave the session as it was.
    func deactivate() {
        let request = next()
        queue.async {
            guard self.isLatest(request) else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
