import Foundation

/// `senko-wait`: pause this chat and resume it later. The work runs in
/// `WaitOffloadBridge`; this file owns help and output.
enum WaitTool {
    static let name = "senko-wait"

    static let help = """
        senko-wait - pause this chat and resume it later

        USAGE:
          senko-wait in <duration> --note <text>
              Resume after 30s..7d (e.g. 10m, 2h, 1d12h).
          senko-wait watch --every <duration> --for <duration> --until <command> --note <text>
              Run <command> every 5m..24h without the model; resume when it exits 0,
              or when --for (max 7d) runs out.
          senko-wait list
          senko-wait cancel <id> | --all

        After in/watch, end your turn. The chat continues with a "⏰ Wait finished" message.
        On iOS a wait resumes while Senko is open, during background refresh, or when the user taps the reminder.

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.argv.count < 2 || call.wantsHelp { return call.help(help) }
        let result = WaitOffloadBridge.run(args: Array(call.argv.dropFirst()),
                                           fsContext: RustNativeInvocation.current?.fsContext ?? 0)
        let exit = (result["exit"] as? NSNumber)?.int32Value ?? 0
        if exit == NativeTool.Exit.invalidArgs { _ = call.help(help) }
        if let json = result["json"] as? [String: Any] { call.emit(json) } else { call.write("{}", to: call.stdout) }
        return exit
    }
}
