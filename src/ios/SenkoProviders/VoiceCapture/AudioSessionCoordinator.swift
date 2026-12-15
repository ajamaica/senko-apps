import AVFoundation
import Foundation

struct CaptureAudioProfile: Equatable {
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions
}

struct CaptureSessionAccess {
    var profile: () -> CaptureAudioProfile
    var configure: (CaptureAudioProfile) throws -> Void
    var activate: (Bool) throws -> Void
    var silenceHint: () -> Bool

    static var live: Self {
        let session = AVAudioSession.sharedInstance()
        return Self(profile: { .init(category: session.category, mode: session.mode, options: session.categoryOptions) },
            configure: { try session.setCategory($0.category, mode: $0.mode, options: $0.options) },
            activate: { try session.setActive($0, options: $0 ? [] : .notifyOthersOnDeactivation) },
            silenceHint: { session.secondaryAudioShouldBeSilencedHint })
    }
}

@MainActor
struct CapturePlaybackAccess {
    var shouldPause: () -> Bool
    var pause: () -> Void
    var resume: () -> Void
    var stop: () -> Void
    static var live: Self {
        Self(shouldPause: {
            let player = VoiceOutputPlayer.shared
            return !player.isPaused && (player.isPlaying || player.isSynthesizing)
        }, pause: { VoiceOutputPlayer.shared.pause() },
             resume: { VoiceOutputPlayer.shared.resume() }, stop: { VoiceOutputPlayer.shared.stopAll() })
    }
}

private final class CaptureSessionWorker {
    // Accessed only on the serial session queue.
    var active = false
}

@MainActor
final class AudioSessionCoordinator {
    enum Intent: Int { case backgroundKeepAlive, replyTTS, mediaAttachment, capture }
    static let shared = AudioSessionCoordinator()
    static let replyTTSPreemptedNotification = Notification.Name("AudioSession.replyTTSPreempted")
    var onInterruptionEnded: (() -> Void)?
    var isCapturing: Bool { intents.contains(.capture) }

    private var intents: Set<Intent> = []
    private var markedActive = false
    private var revision: UInt64 = 0
    private var pausedExternally = false
    private let access: CaptureSessionAccess
    private let playback: CapturePlaybackAccess
    private let notifications: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private let queue = DispatchQueue(label: "com.usesenko.audiosession.apply")
    private let pending = DispatchGroup()
    private let worker = CaptureSessionWorker()

    private convenience init() { self.init(access: .live, playback: .live, notifications: .default) }
    init(access: CaptureSessionAccess, playback: CapturePlaybackAccess, notifications: NotificationCenter) {
        self.access = access
        self.playback = playback
        self.notifications = notifications
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.silenceSecondaryAudioHintNotification, AVAudioSession.routeChangeNotification] {
            observers.append(notifications.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let kind = note.name
                let value = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                let hint = (note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? NSNumber)?.uintValue
                Task { @MainActor [weak self] in self?.handle(kind, interruption: value, hint: hint) }
            })
        }
    }
    deinit { for observer in observers { notifications.removeObserver(observer) } }

    func begin(_ intent: Intent) {
        if intent == .mediaAttachment && intents.contains(.replyTTS) {
            playback.stop()
            notifications.post(name: Self.replyTTSPreemptedNotification, object: nil)
        }
        let previous = top
        intents.insert(intent)
        apply(changed: previous != top)
    }

    @discardableResult
    func beginAndWait(_ intent: Intent, timeout: TimeInterval = 1.0) -> Bool {
        begin(intent)
        let duration = timeout.isFinite ? max(0, timeout) : 1
        let drained = pending.wait(timeout: .now() + duration) == .success
        if !drained { VoiceLog.log("Audio session preparation exceeded its wait budget") }
        return drained
    }

    func end(_ intent: Intent) {
        let previous = top
        guard intents.remove(intent) != nil else { return }
        apply(changed: previous != top)
    }
    func reassertForForeground() { let previous = top; intents.remove(.backgroundKeepAlive); apply(changed: previous != top) }

    private var top: Intent? { intents.max { $0.rawValue < $1.rawValue } }
    private func profile(_ intent: Intent) -> CaptureAudioProfile {
        switch intent {
        case .capture: return .init(category: .record, mode: .measurement, options: [])
        case .mediaAttachment: return .init(category: .playback, mode: .default, options: .duckOthers)
        case .replyTTS: return .init(category: .playback, mode: .spokenAudio, options: .duckOthers)
        case .backgroundKeepAlive: return .init(category: .playback, mode: .default, options: .mixWithOthers)
        }
    }

    private func apply(changed: Bool) {
        let desired = top.map(profile)
        if desired == nil && !markedActive { return }
        let busy = pending.wait(timeout: .now()) == .timedOut
        if let desired, !changed, markedActive, (busy || access.profile() == desired) { return }
        let needsActivation = !markedActive
        markedActive = desired != nil
        revision &+= 1
        let ticket = revision
        let access = access, pending = pending, worker = worker
        pending.enter()
        queue.async { [weak self] in
            defer { pending.leave() }
            do {
                if let desired {
                    // Read on the same queue as writes: earlier queued profiles may
                    // have changed the session since this request was submitted.
                    let reconfigure = access.profile() != desired
                    if reconfigure { try access.configure(desired) }
                    if needsActivation || reconfigure || !worker.active { try access.activate(true) }
                    worker.active = true
                } else { try access.activate(false); worker.active = false }
            } catch {
                worker.active = false
                VoiceLog.log("Audio session configuration failed: \(error.localizedDescription)")
                Task { @MainActor [weak self] in
                    guard let self, self.revision == ticket else { return }
                    self.markedActive = false
                }
            }
        }
    }

    private func pauseForExternalAudio() {
        guard !pausedExternally, playback.shouldPause() else { return }
        pausedExternally = true
        playback.pause()
    }
    private func resumeAfterExternalAudio() {
        guard pausedExternally else { return }
        pausedExternally = false
        playback.resume()
    }
    private func handle(_ name: Notification.Name, interruption: UInt?, hint: UInt?) {
        if name == AVAudioSession.interruptionNotification {
            if interruption == AVAudioSession.InterruptionType.began.rawValue { markedActive = false; pauseForExternalAudio() }
            else if interruption == AVAudioSession.InterruptionType.ended.rawValue {
                apply(changed: true)
                resumeAfterExternalAudio()
                onInterruptionEnded?()
            }
        } else if name == AVAudioSession.silenceSecondaryAudioHintNotification {
            if hint == AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue { pauseForExternalAudio() }
            else if hint == AVAudioSession.SilenceSecondaryAudioHintType.end.rawValue { resumeAfterExternalAudio() }
        } else if access.silenceHint() { pauseForExternalAudio() }
        else { resumeAfterExternalAudio() }
    }
}
