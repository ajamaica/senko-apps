import AVFoundation
import Foundation
import os

/// Owns the silent player and its two mutually exclusive shutdown deadlines.
/// The coordinator remains the sole owner of AVAudioSession configuration.
@MainActor
final class KeepAliveAudio {
    struct Demand {
        var active: Bool
        var background: Bool
        var enabled: Bool
        var sessions: Int
    }

    private let log = Logger(subsystem: "com.usesenko.app", category: "BackgroundAudio")
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var coordinatorHeld = false
    private var foregroundStop: DispatchWorkItem?
    private var idleStop: DispatchSourceTimer?
    private var recovery: DispatchWorkItem?
    private var demand = Demand(active: false, background: false, enabled: false, sessions: 0)
    private(set) var isPlaying = false
    private(set) var suspendCount = 0
    var didChange: () -> Void = {}
    var didRecordEvent: (String) -> Void = { _ in }
    var stopPending: Bool { foregroundStop != nil }
    var sessionIsActive: Bool { coordinatorHeld }

    private var wanted: Bool {
        demand.active && demand.background && demand.enabled && suspendCount == 0
    }

    func evaluate(_ value: Demand) {
        demand = value
        if value.active && value.background && value.enabled && !isPlaying && suspendCount > 2 {
            suspendCount = 0
        }
        if wanted {
            if idleStop != nil { didRecordEvent("audio idle grace cancelled") }
            if foregroundStop != nil { didRecordEvent("audio foreground stop cancelled") }
            cancelStops()
            if !isPlaying { start() }
        } else if isPlaying {
            if !value.active && value.background && value.enabled && suspendCount == 0 {
                foregroundStop?.cancel()
                foregroundStop = nil
                guard idleStop == nil else { return }
                let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
                timer.schedule(deadline: .now() + 60)
                timer.setEventHandler { [weak self] in
                    MainActor.assumeIsolated {
                        self?.idleStop?.cancel()
                        self?.idleStop = nil
                        self?.stop(reason: "idle grace elapsed")
                    }
                }
                idleStop = timer
                timer.resume()
                didRecordEvent("audio idle grace started")
            } else {
                idleStop?.cancel()
                idleStop = nil
                if !value.background && value.sessions > 0 && value.enabled && suspendCount == 0 {
                    guard foregroundStop == nil else { return }
                    let work = DispatchWorkItem { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            self.foregroundStop = nil
                            if !self.wanted { self.stop(reason: "foreground debounce elapsed") }
                        }
                    }
                    foregroundStop = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
                    didRecordEvent("audio foreground stop scheduled")
                } else {
                    stop(reason: "audio no longer requested")
                }
            }
        }
    }

    func suspend() {
        suspendCount += 1
        if suspendCount == 1 { stop(reason: "media playback") }
    }

    func resume() {
        suspendCount = max(0, suspendCount - 1)
        if suspendCount == 0 { evaluate(demand) }
    }

    func interruptionEnded() {
        recovery?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recovery = nil
                if self.isPlaying { self.stop(reason: "interruption recovery") }
                self.evaluate(self.demand)
                if self.isPlaying { self.didRecordEvent("audio interruption recovered") }
            }
        }
        recovery = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func routeChanged() {
        guard wanted, demand.sessions > 0 else { return }
        let neededRecovery = !isPlaying || engine?.isRunning != true
        if isPlaying && engine?.isRunning != true { stop(reason: "audio engine lost its route") }
        evaluate(demand)
        if neededRecovery && isPlaying { didRecordEvent("audio route recovered") }
    }

    func stop(reason: String) {
        cancelStops()
        let changed = isPlaying
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        isPlaying = false
        if coordinatorHeld {
            coordinatorHeld = false
            AudioSessionCoordinator.shared.end(.backgroundKeepAlive)
        }
        if changed {
            didRecordEvent("audio stopped: \(reason)")
            didChange()
        }
    }

    func terminate() {
        recovery?.cancel()
        recovery = nil
        demand = Demand(active: false, background: false, enabled: false, sessions: 0)
        stop(reason: "application terminating")
    }

    private func cancelStops() {
        foregroundStop?.cancel()
        foregroundStop = nil
        idleStop?.cancel()
        idleStop = nil
    }

    private func start() {
        cancelStops()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100),
              let samples = buffer.floatChannelData else { return }
        buffer.frameLength = 44_100
        samples[0].initialize(repeating: 0, count: 44_100)
        AudioSessionCoordinator.shared.begin(.backgroundKeepAlive)
        coordinatorHeld = true
        let nextEngine = AVAudioEngine()
        let nextPlayer = AVAudioPlayerNode()
        nextEngine.attach(nextPlayer)
        nextEngine.connect(nextPlayer, to: nextEngine.mainMixerNode, format: format)
        nextEngine.mainMixerNode.outputVolume = 0.001
        nextPlayer.scheduleBuffer(buffer, at: nil, options: .loops)
        do {
            try nextEngine.start()
            nextPlayer.play()
            engine = nextEngine
            player = nextPlayer
            isPlaying = true
            didRecordEvent("audio started")
            didChange()
        } catch {
            nextPlayer.stop()
            nextEngine.stop()
            coordinatorHeld = false
            AudioSessionCoordinator.shared.end(.backgroundKeepAlive)
            didRecordEvent("audio start failed")
            log.error("Silent audio could not start: \(error.localizedDescription, privacy: .public)")
        }
    }
}
