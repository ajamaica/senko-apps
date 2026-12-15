import Foundation
import UIKit

@MainActor enum PlayerOffloadBridge {
    private static let sessions = PlayerSessions(services: .live)
    static func openPlayer(withUrl url: URL, guestPath: String, completion: @escaping (PlayerBridgeResult) -> Void) {
        sessions.open(url: url, guestPath: guestPath, completion: completion)
    }
    static func pauseSession(_ id: String) -> PlayerBridgeResult { sessions.pause(id) }
    static func resumeSession(_ id: String) -> PlayerBridgeResult { sessions.resume(id) }
    static func seekSession(_ id: String, toSeconds seconds: Double) -> PlayerBridgeResult { sessions.seek(id, seconds: seconds) }
    static func statusForSession(_ id: String) -> PlayerBridgeResult { sessions.status(id) }
    static func stopSession(_ id: String) -> PlayerBridgeResult { sessions.stop(id) }
    static func listSessions() -> PlayerBridgeValue { sessions.list() }
}

@MainActor final class PlayerSessions {
    private final class Session {
        let id: String
        let url: URL
        let guest: String
        let type: PlayerMediaType
        let order: UInt64
        let created: TimeInterval
        let video: (any PlayerVideoChannel)?
        weak var controller: UIViewController?
        var holdsAudio = false
        var pending: UUID?
        init(id: String, request: Opening, type: PlayerMediaType, video: (any PlayerVideoChannel)?) {
            self.id = id; url = request.url; guest = request.guest; order = request.order
            created = request.started; self.type = type; self.video = video; pending = request.key
        }
    }

    private final class Opening {
        let key = UUID()
        let url: URL
        let guest: String
        let started: TimeInterval
        let order: UInt64
        let reply: (PlayerBridgeResult) -> Void
        var sessionID: String?
        var finished = false
        var metadata = PlayerMetadataSummary()
        var timer: Task<Void, Never>?
        var worker: Task<Void, Never>?
        init(url: URL, guest: String, started: TimeInterval, order: UInt64, reply: @escaping (PlayerBridgeResult) -> Void) {
            self.url = url; self.guest = guest; self.started = started; self.order = order; self.reply = reply
        }
    }

    private let services: PlayerPlaybackServices
    private var sessions: [String: Session] = [:]
    private var openings: [UUID: Opening] = [:]
    private var sequence: UInt64 = 0
    private var latestAudioOrder: UInt64 = 0
    private static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "avi", "mkv", "webm", "ts", "mts", "3gp", "3g2"]
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff", "aif", "wma", "caf"]

    init(services: PlayerPlaybackServices) { self.services = services }

    func open(url: URL, guestPath: String, completion: @escaping (PlayerBridgeResult) -> Void) {
        sequence &+= 1
        let request = Opening(url: url, guest: guestPath, started: services.now(), order: sequence, reply: completion)
        openings[request.key] = request
        arm(request, seconds: services.openTimeout) { [weak self] request in self?.expired(request) }
        let suffix = url.pathExtension.lowercased()
        if Self.videoExtensions.contains(suffix) { start(request, type: .video) }
        else if Self.audioExtensions.contains(suffix) { start(request, type: .audio) }
        else {
            let classify = services.classify
            request.worker = Task { [weak self, weak request] in
                let kind = await classify(url)
                guard let self, let request, !request.finished else { return }
                if let kind { self.start(request, type: kind) }
                else { self.finish(request, .failure(.init(message: "Unsupported media file: \(guestPath)"))) }
            }
        }
    }

    private func start(_ request: Opening, type: PlayerMediaType) {
        guard !request.finished else { return }
        if type == .audio {
            guard request.order >= latestAudioOrder else {
                finish(request, .failure(.init(message: "Could not play \(request.guest)")))
                return
            }
            latestAudioOrder = request.order
            let older = sessions.values.filter { $0.type == .audio }.map(\.id)
            for id in older { end(id, stopPlayback: false) }
            // Completing an older request can synchronously open another file.
            guard request.order == latestAudioOrder else {
                finish(request, .failure(.init(message: "Could not play \(request.guest)")))
                return
            }
        }
        var id = services.nextID()
        while sessions[id] != nil { id = services.nextID() }
        let video: (any PlayerVideoChannel)?
        if type == .video {
            services.suspend()
            video = services.makeVideo(request.url)
        } else { video = nil }
        let session = Session(id: id, request: request, type: type, video: video)
        session.holdsAudio = type == .video
        sessions[id] = session; request.sessionID = id

        if let video {
            video.play()
            let remaining = max(0, services.openTimeout - (services.now() - request.started))
            arm(request, seconds: min(services.metadataTimeout, remaining)) { [weak self] request in self?.videoReady(request) }
            let load = services.loadMetadata, url = request.url
            request.worker = Task { [weak self, weak request] in
                await load(url) { [weak request] update in
                    guard let request, !request.finished else { return }
                    request.metadata.accept(update)
                }
                guard let request, !request.finished else { return }
                self?.videoReady(request)
            }
        } else {
            let audio = services.audio, url = request.url
            audio.play(url: url)
            session.controller = services.presentAudio(url)
            guard !request.finished else { return }
            if audio.isActive(url: url) { audioReady(request); return }
            let interval = services.pollInterval
            request.worker = Task { [weak self, weak request] in
                while !Task.isCancelled {
                    guard self != nil, request != nil else { return }
                    if audio.isActive(url: url) {
                        if let request { self?.audioReady(request) }
                        return
                    }
                    do { try await Task.sleep(nanoseconds: Self.nanoseconds(interval)) }
                    catch { return }
                }
            }
        }
    }

    private func arm(_ request: Opening, seconds: TimeInterval, action: @escaping (Opening) -> Void) {
        request.timer?.cancel()
        request.timer = Task { [weak request] in
            do { try await Task.sleep(nanoseconds: Self.nanoseconds(seconds)) }
            catch { return }
            guard let request, !request.finished else { return }
            action(request)
        }
    }

    private static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        UInt64(max(0, min(seconds.isFinite ? seconds : 0, 60)) * 1_000_000_000)
    }

    private func expired(_ request: Opening) {
        guard let id = request.sessionID, let session = sessions[id] else {
            finish(request, .failure(.init(message: "Unsupported media file: \(request.guest)")))
            return
        }
        if session.type == .video { videoReady(request) }
        else if services.audio.isActive(url: session.url) { audioReady(request) }
        else { end(id, stopPlayback: true) }
    }

    private func audioReady(_ request: Opening) {
        guard !request.finished, let id = request.sessionID, let session = sessions[id] else { return }
        let audio = services.audio
        guard audio.isActive(url: session.url) else { return }
        finish(request, .success(.opened(id: id, file: session.guest, type: .audio,
            duration: PlayerMetadataSummary.finite(audio.duration), codec: "unknown", width: 0, height: 0,
            status: audio.isPlaying ? "playing" : "paused")))
    }

    private func videoReady(_ request: Opening) {
        guard !request.finished, let id = request.sessionID, let session = sessions[id], let video = session.video else { return }
        session.controller = services.presentVideo(session.url, video) { [weak self] in self?.end(id, stopPlayback: true) }
        let metadata = request.metadata
        finish(request, .success(.opened(id: id, file: session.guest, type: .video, duration: metadata.duration,
            codec: metadata.codec, width: metadata.width, height: metadata.height, status: "playing")))
    }

    private func finish(_ request: Opening, _ result: PlayerBridgeResult) {
        guard !request.finished else { return }
        request.finished = true
        openings.removeValue(forKey: request.key)
        request.timer?.cancel(); request.timer = nil
        request.worker?.cancel(); request.worker = nil
        if let id = request.sessionID, let session = sessions[id], session.pending == request.key { session.pending = nil }
        request.reply(result)
    }

    func pause(_ id: String) -> PlayerBridgeResult {
        guard let session = sessions[id] else { return missing(id) }
        let time: Double
        if session.type == .audio {
            let audio = services.audio
            if audio.isActive(url: session.url), audio.isPlaying { audio.togglePlayPause() }
            time = audio.currentTime
        } else { session.video?.pause(); time = session.video?.currentTime ?? 0 }
        return .success(.changed(id: id, status: "paused", time: PlayerMetadataSummary.finite(time)))
    }

    func resume(_ id: String) -> PlayerBridgeResult {
        guard let session = sessions[id] else { return missing(id) }
        let time: Double
        if session.type == .audio {
            let audio = services.audio
            if !audio.isActive(url: session.url) { audio.play(url: session.url) }
            else if !audio.isPlaying { audio.togglePlayPause() }
            time = audio.currentTime
        } else { session.video?.play(); time = session.video?.currentTime ?? 0 }
        return .success(.changed(id: id, status: "playing", time: PlayerMetadataSummary.finite(time)))
    }

    func seek(_ id: String, seconds: Double) -> PlayerBridgeResult {
        guard let session = sessions[id] else { return missing(id) }
        guard seconds.isFinite else { return .failure(.init(message: "Invalid seek position")) }
        let duration: Double
        if session.type == .audio { duration = services.audio.isActive(url: session.url) ? services.audio.duration : 0 }
        else { duration = session.video?.duration ?? 0 }
        var position = max(0, seconds)
        if duration.isFinite, duration > 0 { position = min(position, duration) }
        let playing: Bool
        if session.type == .audio {
            if services.audio.isActive(url: session.url) { services.audio.seek(to: position) }
            playing = services.audio.isPlaying
        } else { session.video?.seek(to: position); playing = (session.video?.rate ?? 0) > 0 }
        return .success(.changed(id: id, status: playing ? "playing" : "paused", time: position))
    }

    func status(_ id: String) -> PlayerBridgeResult {
        guard let session = sessions[id] else { return missing(id) }
        if session.type == .video, session.video == nil { return .failure(.init(message: "Video player not available")) }
        return .success(.status(snapshot(session, reportFailure: true)))
    }

    func list() -> PlayerBridgeValue {
        .sessions(sessions.values.sorted { a, b in a.created == b.created ? a.order < b.order : a.created < b.created }
            .map { snapshot($0, reportFailure: false) })
    }

    func stop(_ id: String) -> PlayerBridgeResult {
        guard sessions[id] != nil else { return missing(id) }
        end(id, stopPlayback: true)
        return .success(.stopped(id: id))
    }

    private func end(_ id: String, stopPlayback: Bool) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        if stopPlayback {
            if session.type == .audio {
                if services.audio.isActive(url: session.url) || services.audio.isLoading(url: session.url) { services.audio.stop() }
            } else { session.video?.pause() }
        }
        PlayerPresentation.close(session.controller)
        if session.holdsAudio { session.holdsAudio = false; services.resume() }
        if let key = session.pending, let request = openings[key] {
            let message = session.type == .audio ? "Could not play \(session.guest)" : "Session '\(id)' not found"
            finish(request, .failure(.init(message: message)))
        }
    }

    private func snapshot(_ session: Session, reportFailure: Bool) -> PlayerSnapshot {
        let state: String, time: Double, duration: Double, rate: Float
        if session.type == .audio {
            if services.audio.isActive(url: session.url) {
                state = services.audio.isPlaying ? "playing" : "paused"
                time = services.audio.currentTime; duration = services.audio.duration; rate = services.audio.rate
            } else { state = "stopped"; time = 0; duration = 0; rate = 1 }
        } else {
            let video = session.video
            rate = video?.rate ?? 0
            state = reportFailure && video?.failed == true ? "error" : rate > 0 ? "playing" : "paused"
            time = video?.currentTime ?? 0; duration = video?.duration ?? 0
        }
        return .init(id: session.id, file: session.guest, mediaType: session.type, status: state,
                     currentTime: PlayerMetadataSummary.finite(time), duration: PlayerMetadataSummary.finite(duration),
                     rate: rate.isFinite ? rate : 0)
    }

    private func missing(_ id: String) -> PlayerBridgeResult { .failure(.init(message: "Session '\(id)' not found")) }
}
