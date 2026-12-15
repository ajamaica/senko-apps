import Combine
import Foundation

@MainActor
protocol SpeechControlling: AnyObject {
    func toggleSpeechPause()
    func stopSpeech()
    func nextSpeechSpeed()
    func disableSpeech(resetSpeed: Bool)
}

@MainActor
final class VoiceOutputState: ObservableObject {
    static let shared = VoiceOutputState()

    @Published var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            VoiceOutputPreferences.isEnabled = isEnabled
            if !isEnabled {
                isMuted = false
                stopOutput()
            }
        }
    }
    @Published var isMuted: Bool {
        didSet {
            guard oldValue != isMuted else { return }
            VoiceOutputPreferences.isMuted = isMuted
            if isMuted { stopOutput() }
        }
    }
    @Published var isReadingAloud = false
    @Published var speechPaused = false
    @Published var speechSpeed: Float

    weak var activeController: (any SpeechControlling)?
    var canPlay: Bool { isEnabled && !isMuted }

    private init() {
        isEnabled = VoiceOutputPreferences.isEnabled
        isMuted = VoiceOutputPreferences.isMuted
        speechSpeed = VoiceOutputPreferences.speedMultiplier
    }

    private func stopOutput() {
        VoiceOutputPlayer.shared.stopAll()
        activeController?.stopSpeech()
    }

    func registerActive(_ controller: any SpeechControlling) {
        activeController = controller
    }

    func syncState(reading: Bool, paused: Bool, speed: Float) {
        if isReadingAloud != reading { isReadingAloud = reading }
        if speechPaused != paused { speechPaused = paused }
        if speechSpeed != speed { speechSpeed = speed }
    }

    func togglePause() {
        if let activeController {
            activeController.toggleSpeechPause()
        } else if VoiceOutputPlayer.shared.isPaused {
            VoiceOutputPlayer.shared.resume()
        } else {
            VoiceOutputPlayer.shared.pause()
        }
    }

    func stop() {
        if let activeController {
            activeController.stopSpeech()
        } else {
            VoiceOutputPlayer.shared.stopAll()
        }
        isReadingAloud = false
        speechPaused = false
    }

    func disable() {
        activeController?.disableSpeech(resetSpeed: true)
        isEnabled = false
    }

    func handleLiveActivityToggle() {
        guard isReadingAloud else { return }
        togglePause()
        BackgroundKeepAliveManager.shared.audioPlaybackStateChanged(source: AgentLiveActivityManager.userAudioToggleSource)
    }
}
