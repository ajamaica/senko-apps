import Foundation

/// Native-shell adapter for the app's debug RPC bridge. Log reading remains
/// available in Release; every RPC call and the hang test are Debug-only.
enum DebugTool {
    static let name = "senko-debug"
    static let rpcCommands: Set<String> = [
        "discover", "viewTree", "search", "inspect", "highlight", "trace", "ls",
        "read", "write", "exec", "screenshot", "snapshot", "overlay"
    ]
    private static let commands = rpcCommands.union(["logs"])
    private static let help = """
    senko-debug — inspect the running app from its native shell

    Usage: senko-debug <command> [options]

    discover                         Show the RPC catalog
    viewTree [--maxDepth N]           Read the view hierarchy
    search <keyword> [--scope all|text|type]
    inspect <address>
    highlight <address> [--color COLOR] [--duration SECONDS]
    trace [--last]
    ls [path] [--recursive] [--maxDepth N]
    read <path> [--offset N] [--limit N] [--base64]
    write <path> [--content TEXT] [--encoding utf8|base64] [--mode 0644]
    exec <command...>
    screenshot [--scale N]
    snapshot <list|get|clear|enable|disable> [--type markdown|messageList] [--id ID]
    overlay <enable|disable|mode> [--mode MODE] [--type TYPE] [--address ADDRESS]
    logs [--last N] [--minutes N] [--grep TEXT]

    Options: --help / -h, --compact, --quiet / -q
    Put --compact after the command. The shared argument parser treats a leading
    --compact followed by a word as an option/value pair.
    write reads stdin when --content is absent. exec joins its remaining arguments
    with spaces; shell quoting is not reconstructed. ls leaves the default path
    to the RPC handler. Overlay modes: all, byType, byTypePrefix, byAddress.
    Only logs is available in Release. RPC commands require a Debug build and
    call the in-process dispatcher; they do not use a network connection.
    """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        guard commands.contains(command) else {
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Use --help for valid commands.")
        }
        if command == "logs" {
            let query = SenkoLogReader.Query(limit: ((call.value("--last") ?? "") as NSString).integerValue,
                                            minutes: ((call.value("--minutes") ?? "") as NSString).integerValue,
                                            grep: call.value("--grep"))
            return call.ok(command, SenkoLogReader.read(query))
        }
        #if DEBUG
        // These commands can tap and type on screen. The publish sheet is the person's to answer.
        if PublishConsentCoordinator.sheetIsPending {
            return call.fail(command, .notAvailable, "A confirmation sheet is waiting for the person. '\(command)' cannot run until they answer it.",
                             exit: NativeTool.Exit.notAvailable)
        }
        return dispatch(command, call)
        #else
        return call.fail(command, .internalError, "'\(command)' requires a Debug build (DebugLocalDispatch is compiled out in Release). Only 'logs' works in Release builds.")
        #endif
    }

    static func firstPositional(_ call: NativeToolCall) -> String? { call.positionals.first }

    #if DEBUG

    private struct Route {
        let method: String
        var operand: String? = nil
        var usage: String? = nil
        var strings: [String] = []
        var integers: [String] = []
        var doubles: [String] = []
        var switches: [String] = []
    }
    private static let routes: [String: Route] = [
        "discover": Route(method: "rpc.discover"),
        "viewTree": Route(method: "debug.viewTree", integers: ["maxDepth"]),
        "search": Route(method: "debug.search", operand: "keyword", usage: "search requires a keyword. Usage: senko-debug search <keyword> [--scope all|text|type]", strings: ["scope"]),
        "inspect": Route(method: "debug.inspect", operand: "address", usage: "inspect requires a view address. Usage: senko-debug inspect <address>"),
        "highlight": Route(method: "debug.highlight", operand: "address", usage: "highlight requires a view address. Usage: senko-debug highlight <address> [--color red] [--duration 2.0]", strings: ["color"], doubles: ["duration"]),
        "trace": Route(method: "debug.agentTrace", switches: ["last"]),
        "ls": Route(method: "debug.ls", operand: "path", integers: ["maxDepth"], switches: ["recursive"]),
        "read": Route(method: "debug.readFile", operand: "path", usage: "read requires a path. Usage: senko-debug read <path> [--offset N] [--limit N] [--base64]", integers: ["offset", "limit"], switches: ["base64"]),
        "write": Route(method: "debug.writeFile", operand: "path", usage: "write requires a path. Usage: senko-debug write <path> --content <text> [--encoding utf8|base64] [--mode 0644]", strings: ["encoding", "mode"]),
        "screenshot": Route(method: "debug.screenshot", doubles: ["scale"])
    ]

    private static func dispatch(_ command: String, _ call: NativeToolCall) -> Int32 {
        if command == "exec" {
            let tail = call.argumentsAfterSubcommand
            guard !tail.isEmpty else { return call.usage(command, "exec requires a command. Usage: senko-debug exec <command...>") }
            return invoke(call, action: command, method: "debug.shellExecute", params: ["command": tail.joined(separator: " ")])
        }
        if command == "snapshot" || command == "overlay" { return nested(command, call) }
        guard let route = routes[command] else { return call.usage(command, "Unknown command '\(command)'. Use --help for valid commands.") }
        var params: [String: Any] = [:]
        if let field = route.operand {
            if let value = firstPositional(call) { params[field] = value }
            else if let usage = route.usage { return call.usage(command, usage) }
        }
        for key in route.strings { if let value = call.value("--" + key) { params[key] = value } }
        for key in route.integers where call.value("--" + key) != nil { params[key] = (call.value("--" + key)! as NSString).integerValue }
        for key in route.doubles {
            guard let text = call.value("--" + key) else { continue }
            let number = (text as NSString).doubleValue
            guard number.isFinite else { return call.usage(command, "--\(key) must be finite.") }
            params[key] = number
        }
        for key in route.switches where call.has("--" + key) { params[key] = true }
        if command == "write" {
            guard let content = call.value("--content") ?? call.readStdin() else {
                return call.usage(command, "write requires --content <text> or stdin.")
            }
            params["content"] = content
        }
        return invoke(call, action: command, method: route.method, params: params)
    }

    private static func nested(_ command: String, _ call: NativeToolCall) -> Int32 {
        let snapshot = command == "snapshot"
        guard let action = firstPositional(call) else {
            return call.usage(command, snapshot
                ? "snapshot requires a subcommand. Usage: senko-debug snapshot <list|get|clear|enable|disable> [--type markdown|messageList] [--id X]"
                : "overlay requires a subcommand. Usage: senko-debug overlay <enable|disable|mode> [--mode all|byType|byTypePrefix|byAddress] [--type X] [--address X]")
        }
        let allowed = snapshot ? ["list", "get", "clear", "enable", "disable"] : ["enable", "disable", "mode"]
        guard allowed.contains(action) else {
            return call.usage(command, "unknown \(command) subcommand '\(action)'. Valid: \(allowed.joined(separator: "|"))")
        }
        let prefix = snapshot
            ? (call.value("--type") == "messageList" ? "debug.messageListSnapshot." : "debug.markdownSnapshot.")
            : "debug.debugOverlay."
        var method = prefix + action
        var params: [String: Any] = [:]
        if action == "enable" || action == "disable" {
            method = prefix + "setEnabled"
            params["enabled"] = action == "enable"
        } else if snapshot && action == "get" {
            if let id = call.value("--id") { params["id"] = id }
        } else if !snapshot && action == "mode" {
            method = prefix + "setMode"
            for key in ["mode", "type", "address"] { if let value = call.value("--" + key) { params[key] = value } }
        }
        return invoke(call, action: command + "." + action, method: method, params: params)
    }

    private static func invoke(_ call: NativeToolCall, action: String, method: String, params: [String: Any]) -> Int32 {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        guard let bytes = try? JSONSerialization.data(withJSONObject: request), let text = String(data: bytes, encoding: .utf8) else {
            return call.fail(action, .internalError, "could not encode RPC request")
        }
        let reply = DebugLocalDispatch.shared.dispatch(envelopeJSON: text)
        guard let value = try? JSONSerialization.jsonObject(with: Data(reply.utf8)), let envelope = value as? [String: Any] else {
            return call.fail(action, .internalError, "unexpected RPC response: \(reply)")
        }
        if let error = envelope["error"] { return call.fail(action, .internalError, String(describing: error)) }
        return call.ok(action, envelope["result"] ?? [String: Any]())
    }
    #endif
}

#if DEBUG
enum HangTestTool {
    static let name = "senko-hangtest"
    private static let wake = NSCondition()
    private static var generation: UInt64 = 0

    static func abort(_ signal: Int32) -> Bool {
        wake.lock()
        NSLog("[HangTest] abort requested by signal %d", signal)
        generation &+= 1
        wake.broadcast()
        wake.unlock()
        return true
    }

    static func run(_ call: NativeToolCall) -> Int32 {
        wake.lock()
        let start = generation
        NSLog("[HangTest] handler entered — will block until aborted")
        wake.unlock()
        call.write("senko-hangtest: wedged; send a signal to abort", to: call.stdout)
        wake.lock()
        let deadline = Date().addingTimeInterval(600)
        while generation == start && Date() < deadline { _ = wake.wait(until: deadline) }
        let aborted = generation != start
        wake.unlock()
        if aborted {
            NSLog("[HangTest] abort observed — returning so the guest task can exit")
            call.write("senko-hangtest: aborted", to: call.stdout)
            return 0
        }
        NSLog("[HangTest] wait expired after ten minutes")
        call.write("senko-hangtest: timed out", to: call.stdout)
        return 1
    }
}
#endif
