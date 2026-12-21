import AVFoundation
import Foundation
#if !targetEnvironment(macCatalyst)
import MediaPlayer
#endif
import UIKit

/// `apple-media`: control the system music player, set the volume, and
/// search the media library.
enum MediaTool {
    static let name = "apple-media"

    static let help = """
        apple-media - Control iOS music playback and search the media library

        USAGE:
          apple-media [command] [options]

        COMMANDS:
          now-playing  Get currently playing track info (default when no command given)
          play         Resume playback
          pause        Pause playback
          toggle       Toggle play/pause
          next         Skip to next track
          prev         Skip to previous track
          volume       Get or set system volume
          search       Search the media library
          play-search  Search and immediately play the first result

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        VOLUME OPTIONS:
          --set <0.0-1.0>      Set volume level

        SEARCH OPTIONS:
          --query <text>       Search query (required)
          --type <type>        song, album, artist, playlist (default: song)
          --limit <N>          Maximum results (default: 100)

        PLAY-SEARCH OPTIONS:
          --query <text>       Search query (required)
          --type <type>        song, album, artist (default: song)

        EXAMPLES:
          apple-media                    (same as: apple-media now-playing)
          apple-media play
          apple-media toggle
          apple-media volume --set 0.5
          apple-media search --query "Beatles" --type artist
          apple-media play-search --query "Bohemian Rhapsody"

        """

    // Player reads stay on the handler thread, never main: nowPlayingItem can
    // block on an account (DSID) lookup in iTunesCloud, and holding the main
    // thread through that got the app killed by the watchdog (0x8BADF00D).
    // MPMusicPlayerController doesn't need the main thread for these calls.
    #if !targetEnvironment(macCatalyst)
    private static var player: MPMusicPlayerController { .systemMusicPlayer }
    #endif

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        #if targetEnvironment(macCatalyst)
        return call.fail(call.subcommand ?? "now-playing", .notAvailable,
                         "Apple Music system player control is not available on Mac.",
                         exit: NativeTool.Exit.notAvailable)
        #else
        // Bare `apple-media` (or flags only) is the read-only now-playing query.
        switch call.subcommand ?? "now-playing" {
        case "now-playing": return call.ok("now-playing", nowPlaying())
        case "play":
            player.play()
            return call.ok("play", ["status": "playing"])
        case "pause":
            player.pause()
            return call.ok("pause", ["status": "paused"])
        case "toggle":
            let player = player
            if player.playbackState == .playing {
                player.pause()
                return call.ok("toggle", ["status": "paused"])
            }
            player.play()
            return call.ok("toggle", ["status": "playing"])
        case "next":
            player.skipToNextItem()
            return call.ok("next", ["status": "next", "now_playing": currentTrack()])
        case "prev":
            player.skipToPreviousItem()
            return call.ok("prev", ["status": "previous", "now_playing": currentTrack()])
        case "volume": return volume(call)
        case "search": return search(call)
        case "play-search": return playSearch(call)
        case let other:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: now-playing, play, pause, toggle, next, prev, volume, search, play-search. Use --help for details.")
        }
        #endif
    }

    #if !targetEnvironment(macCatalyst)
    // MARK: - Player

    private static func nowPlaying() -> [String: Any] {
        let player = player
        var data: [String: Any]
        if let item = player.nowPlayingItem {
            data = [
                "title": item.title ?? NSNull(),
                "artist": item.artist ?? NSNull(),
                "album": item.albumTitle ?? NSNull(),
                "duration_seconds": item.playbackDuration,
                "playback_time": player.currentPlaybackTime,
                "artwork_available": item.artwork != nil ? 1 : 0, // a number, not a bool, as it always printed
            ]
        } else {
            data = [
                "title": NSNull(), "artist": NSNull(), "album": NSNull(),
                "duration_seconds": NSNull(), "playback_time": NSNull(), "artwork_available": false,
            ]
        }
        data["playback_state"] = switch player.playbackState {
        case .playing: "playing"
        case .paused: "paused"
        case .stopped: "stopped"
        case .interrupted: "interrupted"
        case .seekingForward: "seeking_forward"
        case .seekingBackward: "seeking_backward"
        @unknown default: "unknown"
        }
        return data
    }

    /// The track playing after a short pause for a skip or play to take effect.
    private static func currentTrack() -> Any {
        usleep(300_000)
        guard let item = player.nowPlayingItem else { return NSNull() }
        return ["title": item.title ?? NSNull(), "artist": item.artist ?? NSNull(), "album": item.albumTitle ?? NSNull()] as [String: Any]
    }

    private static func volume(_ call: NativeToolCall) -> Int32 {
        if let text = call.value("--set") {
            let level = min(max((text as NSString).floatValue, 0), 1)
            // MPVolumeView is a UIView, so this is the one main-thread hop. It is
            // pure UIKit (no IPC), and the timeout guards against a wedged main queue.
            let (_, timedOut) = NativeTool.onMain(timeout: 3) { () -> Bool? in
                let slider = MPVolumeView(frame: .zero).subviews.lazy.compactMap { $0 as? UISlider }.first
                slider?.value = level
                slider?.sendActions(for: .touchUpInside)
                return nil
            }
            if timedOut {
                return call.fail("volume", .internalError, "Timed out waiting for the main thread to apply the volume change.")
            }
            usleep(100_000)
        }
        return call.ok("volume", ["volume": AVAudioSession.sharedInstance().outputVolume])
    }

    // MARK: - Library

    /// Serializes authorization requests so two commands can't race the system dialog.
    private static let authQueue = DispatchQueue(label: "com.usesenko.media.auth")

    /// Prints `authorization_denied` and returns false unless media library access is granted.
    private static func ensureAccess(_ call: NativeToolCall, _ action: String) -> Bool {
        var status = MPMediaLibraryAuthorizationStatus.notDetermined
        authQueue.sync {
            let done = DispatchSemaphore(value: 0)
            MPMediaLibrary.requestAuthorization { granted in
                status = granted
                done.signal()
            }
            _ = done.wait(timeout: .now() + 30)
        }
        guard status == .authorized else {
            call.fail(action, .authorizationDenied, "Media library access not granted. "
                + "To grant access, open Settings > Privacy & Security > Media & Apple Music "
                + "and enable Senko.", exit: NativeTool.Exit.authDenied)
            return false
        }
        return true
    }

    /// A library query for titles containing `text`, or nil for an unknown type.
    private static func query(_ type: String, matching text: String, allowPlaylists: Bool) -> MPMediaQuery? {
        let (query, property): (MPMediaQuery, String)
        switch type {
        case "song": (query, property) = (.songs(), MPMediaItemPropertyTitle)
        case "album": (query, property) = (.albums(), MPMediaItemPropertyAlbumTitle)
        case "artist": (query, property) = (.artists(), MPMediaItemPropertyArtist)
        case "playlist" where allowPlaylists: (query, property) = (.playlists(), MPMediaPlaylistPropertyName)
        default: return nil
        }
        query.addFilterPredicate(MPMediaPropertyPredicate(value: text, forProperty: property, comparisonType: .contains))
        return query
    }

    private static func search(_ call: NativeToolCall) -> Int32 {
        guard ensureAccess(call, "search") else { return NativeTool.Exit.authDenied }
        guard let text = call.value("--query") else {
            _ = call.help(help)
            return call.usage("search", "Required: --query")
        }
        let type = call.value("--type") ?? "song"
        let limit = call.value("--limit").map { ($0 as NSString).integerValue } ?? 100
        guard let query = query(type, matching: text, allowPlaylists: true) else {
            _ = call.help(help)
            return call.usage("search", "--type must be song, album, artist, or playlist")
        }

        let items = query.items ?? []
        let results = items.prefix(max(limit, 0)).map { item -> [String: Any] in
            [
                "title": item.title ?? NSNull(),
                "artist": item.artist ?? NSNull(),
                "album": item.albumTitle ?? NSNull(),
                "duration_seconds": item.playbackDuration,
                "track_number": item.albumTrackNumber,
                "genre": item.genre ?? NSNull(),
                "play_count": item.playCount,
            ]
        }
        var data: [String: Any] = ["results": results, "query": text, "type": type, "count": results.count]
        if items.count > limit {
            data["_warning"] = "Results truncated by --limit. Returned \(limit) of \(items.count) total records. "
                + "Use a larger --limit to retrieve more data."
            data["total_available"] = items.count
        }
        return call.ok("search", data)
    }

    private static func playSearch(_ call: NativeToolCall) -> Int32 {
        guard ensureAccess(call, "play-search") else { return NativeTool.Exit.authDenied }
        guard let text = call.value("--query") else {
            _ = call.help(help)
            return call.usage("play-search", "Required: --query")
        }
        guard let query = query(call.value("--type") ?? "song", matching: text, allowPlaylists: false) else {
            _ = call.help(help)
            return call.usage("play-search", "--type must be song, album, or artist")
        }
        guard let items = query.items, !items.isEmpty else {
            return call.fail("play-search", .noData, "No results for '\(text)'")
        }
        let player = player
        player.setQueue(with: query)
        player.play()
        return call.ok("play-search", ["status": "playing", "now_playing": currentTrack()])
    }
    #endif
}
