import Foundation

/// `senko-slides`: editable DeckCraft presentations. Help text and the work
/// live in `DecksOffloadBridge`; output is always pretty JSON.
enum DecksTool {
    static let name = "senko-slides"

    static func run(_ call: NativeToolCall) -> Int32 {
        let wantsHelp = call.argv.count <= 1 || call.has("--help") || call.argv[1] == "help"
        if !wantsHelp {
            if RustNativeInvocation.current?.backgroundCheck == true,
               UserDefaults.standard.object(forKey: "offloadPermission.\(name)") == nil {
                write(call, NativeTool.failure(name, "unknown", .authorizationDenied,
                                               "Slides must be set to Allow before using it in a background check."))
                return NativeTool.Exit.authDenied
            }
            if let refused = call.refuseInBackgroundCheck() { return refused }
        }
        let result = DecksOffloadBridge.run(args: Array(call.argv.dropFirst()),
                                            fsContext: RustNativeInvocation.current?.fsContext ?? 0)
        if let help = result["help"] as? String {
            call.write(help, to: call.stdout)
        } else {
            write(call, result["json"] as? [String: Any])
        }
        return (result["exit"] as? NSNumber)?.int32Value ?? 0
    }

    private static func write(_ call: NativeToolCall, _ json: [String: Any]?) {
        call.write(json.map { NativeTool.render($0, compact: false, quiet: false) } ?? "{}", to: call.stdout)
    }
}
