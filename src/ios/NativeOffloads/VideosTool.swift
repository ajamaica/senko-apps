import Foundation

/// `senko-videos`: the Videos editor for the agent. The work runs in
/// `VideosOffloadBridge`; output is always pretty JSON (no --compact/-q).
enum VideosTool {
    static let name = "senko-videos"

    static func run(_ call: NativeToolCall) -> Int32 {
        // An unset Videos permission defaults to Ask Once, including background checks.
        if RustNativeInvocation.current?.backgroundCheck == true,
           UserDefaults.standard.object(forKey: "offloadPermission.\(name)") == nil {
            write(call, NativeTool.failure(name, "unknown", .authorizationDenied,
                                           "Videos must be set to Allow before using it in a background check."))
            return NativeTool.Exit.authDenied
        }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        let result = VideosOffloadBridge.run(args: Array(call.argv.dropFirst()),
                                             fsContext: RustNativeInvocation.current?.fsContext ?? 0)
        write(call, result["json"] as? [String: Any])
        return (result["exit"] as? NSNumber)?.int32Value ?? 0
    }

    private static func write(_ call: NativeToolCall, _ json: [String: Any]?) {
        call.write(json.map { NativeTool.render($0, compact: false, quiet: false) } ?? "{}", to: call.stdout)
    }
}
