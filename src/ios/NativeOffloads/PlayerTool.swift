import Foundation

/// `apple-player`: media playback in the native player, through `PlayerOffloadBridge`
/// (main actor).
enum PlayerTool {
    static let name = "apple-player"

    static let help = """
        apple-player - Media playback using native AVPlayer

        USAGE:
          apple-player <command> [options]

        COMMANDS:
          play <file>               Open media file in native player
          pause <session_id>        Pause playback
          resume <session_id>       Resume playback
          seek <session_id> <secs>  Seek to position in seconds
          status <session_id>       Get current playback status
          stop <session_id>         Stop playback and close player
          list                      List active playback sessions

        OPTIONS FOR EVERY COMMAND:
          --help, -h                Print this help and exit with status 0; runs nothing else
          --compact                 Print the JSON on one line, not indented with sorted keys
          -q, --quiet               Print only "data" ({} if none); on failure only "error"

        EXAMPLES:
          apple-player play /var/senko/workspace/video.mp4
          apple-player pause abc123
          apple-player seek abc123 30.5
          apple-player status abc123
          apple-player stop abc123
          apple-player list

        """

    /// A session command: the bridge's result, or its error message.
    private typealias Control = @MainActor (String) -> PlayerBridgeResult

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        switch call.subcommand {
        case "play": return play(call)
        case "pause": return control(call, "pause", PlayerOffloadBridge.pauseSession)
        case "resume": return control(call, "resume", PlayerOffloadBridge.resumeSession)
        case "seek":
            let positionals = call.positionals
            guard positionals.count >= 2 else { return call.usage("seek", "Usage: apple-player seek <session_id> <seconds>") }
            let seconds = (positionals[1] as NSString).doubleValue
            return control(call, "seek") { PlayerOffloadBridge.seekSession($0, toSeconds: seconds) }
        case "status": return control(call, "status", PlayerOffloadBridge.statusForSession)
        case "stop": return control(call, "stop", PlayerOffloadBridge.stopSession)
        case "list":
            let result = NativeTool.onMain { PlayerOffloadBridge.listSessions() }
            return call.ok("list", result?.object ?? [:])
        case nil:
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        case let other?:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: play, pause, resume, stop, seek, status, list. Use --help for details.")
        }
    }

    private static func play(_ call: NativeToolCall) -> Int32 {
        guard let guestPath = call.positionals.first else {
            _ = call.help(help)
            return call.usage("play", "No file path provided. Usage: apple-player play <file>")
        }
        // Inside the runtime every path goes through its file table; the prefixes
        // keep guest paths working without one.
        let resolvesAsGuest = RustNativeInvocation.current != nil
            || ["/var/senko/", "/var/minis/", "/home/", "/tmp/"].contains { guestPath.hasPrefix($0) }
        let hostPath = resolvesAsGuest ? call.hostPath(guestPath) : guestPath
        guard let hostPath, FileManager.default.fileExists(atPath: hostPath) else {
            return call.fail("play", .invalidArgs, "File not found: \(guestPath)")
        }

        let url = URL(fileURLWithPath: hostPath)
        let reply = PlayerReply()
        let done = DispatchSemaphore(value: 0)
        _ = NativeTool.onMain {
            PlayerOffloadBridge.openPlayer(withUrl: url, guestPath: guestPath) { result in
                reply.set(result)
                done.signal()
            }
        }
        // The bridge bounds loading to five seconds while the main actor stays free.
        _ = done.wait(timeout: .now() + 10)

        switch reply.value {
        case .success(let value): return call.ok("play", value.object)
        case .failure(let error): return call.fail("play", .internalError, error.message)
        case nil: return call.ok("play", [:])
        }
    }

    private static func control(_ call: NativeToolCall, _ action: String, _ command: @escaping Control) -> Int32 {
        guard let sessionId = call.positionals.first else {
            return call.usage(action, "No session_id provided. Usage: apple-player \(action) <session_id>")
        }
        switch NativeTool.onMain({ command(sessionId) }) {
        case .success(let value): return call.ok(action, value.object)
        case .failure(let error): return call.fail(action, .invalidArgs, error.message)
        case nil: return call.ok(action, [:])
        }
    }
}

/// `openPlayer`'s reply, handed from the main thread to the waiting handler thread.
private final class PlayerReply: @unchecked Sendable {
    private let lock = NSLock()
    private var result: PlayerBridgeResult?
    var value: PlayerBridgeResult? { lock.lock(); defer { lock.unlock() }; return result }
    func set(_ result: PlayerBridgeResult) { lock.lock(); self.result = result; lock.unlock() }
}
