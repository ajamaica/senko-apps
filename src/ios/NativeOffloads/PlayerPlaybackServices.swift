import AVFoundation
import Foundation
import UIKit

@MainActor protocol PlayerAudioChannel: AnyObject {
    var isPlaying: Bool { get }
    var currentTime: Double { get }
    var duration: Double { get }
    var rate: Float { get }
    func isActive(url: URL) -> Bool
    func isLoading(url: URL) -> Bool
    func play(url: URL)
    func togglePlayPause()
    func seek(to: Double)
    func stop()
}

extension GlobalAudioPlayer: PlayerAudioChannel {}

@MainActor protocol PlayerVideoChannel: AnyObject {
    var currentTime: Double { get }
    var duration: Double { get }
    var rate: Float { get }
    var failed: Bool { get }
    var nativePlayer: AVPlayer? { get }
    func play()
    func pause()
    func seek(to seconds: Double)
}

@MainActor private final class NativeVideoChannel: PlayerVideoChannel {
    let player: AVPlayer
    init(url: URL) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        player = AVPlayer(url: url)
    }
    var nativePlayer: AVPlayer? { player }
    var currentTime: Double { player.currentTime().seconds }
    var duration: Double { player.currentItem?.duration.seconds ?? 0 }
    var rate: Float { player.rate }
    var failed: Bool { player.currentItem?.status == .failed }
    func play() { player.play() }
    func pause() { player.pause() }
    func seek(to seconds: Double) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard time.isNumeric else { return }
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

@MainActor struct PlayerPlaybackServices {
    var audio: any PlayerAudioChannel
    var makeVideo: (URL) -> any PlayerVideoChannel
    var classify: @MainActor (URL) async -> PlayerMediaType?
    var loadMetadata: @MainActor (URL, @escaping @MainActor @Sendable (PlayerMetadataUpdate) -> Void) async -> Void
    var presentAudio: (URL) -> UIViewController?
    var presentVideo: (URL, any PlayerVideoChannel, @escaping () -> Void) -> UIViewController?
    var suspend: () -> Void
    var resume: () -> Void
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var nextID: () -> String = { String(UUID().uuidString.prefix(8)).lowercased() }
    var openTimeout: TimeInterval = 5
    var metadataTimeout: TimeInterval = 4
    var pollInterval: TimeInterval = 0.05

    static var live: Self {
        .init(audio: GlobalAudioPlayer.shared, makeVideo: { NativeVideoChannel(url: $0) },
              classify: PlayerAssetReader.classify, loadMetadata: PlayerAssetReader.metadata,
              presentAudio: PlayerPresentation.audio, presentVideo: PlayerPresentation.video,
              suspend: { BackgroundKeepAliveManager.shared.suspendSilentAudioForMedia(caller: "CLI video") },
              resume: { BackgroundKeepAliveManager.shared.resumeSilentAudioForMedia(caller: "CLI video") })
    }
}

@MainActor enum PlayerAssetReader {
    static func classify(_ url: URL) async -> PlayerMediaType? {
        guard let tracks = try? await AVURLAsset(url: url).load(.tracks) else { return nil }
        if tracks.contains(where: { $0.mediaType == .video }) { return .video }
        return tracks.contains(where: { $0.mediaType == .audio }) ? .audio : nil
    }

    static func metadata(_ url: URL, update: @escaping @MainActor @Sendable (PlayerMetadataUpdate) -> Void) async {
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration) { update(.duration(duration.seconds)) }
        guard !Task.isCancelled, let tracks = try? await asset.load(.tracks) else { return }
        for (index, track) in tracks.enumerated() {
            update(.track(index: index, video: track.mediaType == .video, codec: nil, width: nil, height: nil))
        }
        for (index, track) in tracks.enumerated() {
            guard !Task.isCancelled else { return }
            let video = track.mediaType == .video
            if let formats = try? await track.load(.formatDescriptions), let first = formats.first {
                let code = CMFormatDescriptionGetMediaSubType(first)
                let bytes = [UInt8((code >> 24) & 255), UInt8((code >> 16) & 255), UInt8((code >> 8) & 255), UInt8(code & 255)]
                let codec = String(bytes.map { Character(UnicodeScalar(UInt32($0))!) }).trimmingCharacters(in: .whitespacesAndNewlines)
                update(.track(index: index, video: video, codec: codec, width: nil, height: nil))
            }
            guard !Task.isCancelled else { return }
            if video, let size = try? await track.load(.naturalSize) {
                update(.track(index: index, video: true, codec: nil, width: size.width, height: size.height))
            }
        }
    }
}
