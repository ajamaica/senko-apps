import Foundation

/// `senko-config`: read or change Senko app settings through `ConfigOffloadBridge`.
///
/// The Rust runtime dispatches /usr/local/bin/senko-config here on the guest's
/// thread with positional arguments (subcommand, path, value). The bridge
/// blocks this thread, never the main thread, while the user answers the sheet.
enum ConfigTool {
    static let name = "senko-config"

    // Exit codes of the CLI contract, besides 0 and 2 (invalid args / validation failed).
    private static let exitTimeout: Int32 = 124
    private static let exitUserRejected: Int32 = 125
    private static let exitPermissionDenied: Int32 = 126

    static let help = """
        senko-config - read or change Senko app settings (logged + revertable)

        USAGE:
          senko-config <subcommand> [args]

        DISCOVERY:
          list-topics                  Show all configurable topics.
          topic-help <topic>           Show fields under one topic.

        FIELD I/O:
          get <path> [--filter <kw>] [--page N] [--page-size N]
                                       Read one field. --filter (-f) does
                                       case-insensitive AND matching on
                                       whitespace-separated keywords against the
                                       JSON form of each array element (or the
                                       whole value for scalars). Envelope adds
                                       total/matched/filtered fields.
                                       --page (-p, default 1) and --page-size
                                       (-s, default 20, max 100) paginate array
                                       results. Filter runs first; pagination
                                       total reflects the post-filter count.
                                       Pagination is ignored on scalar fields.
          set <path> <value-json>      Write one field. Triggers user confirm.
          set <path> --file <f>        Read value-json from file <f> instead of an
                                       argv positional. Use this when the value
                                       contains quotes / backslashes / newlines /
                                       $ / backticks (e.g. soul.body) — it bypasses
                                       shell escaping. Write the JSON to a temp file
                                       first, then: set <path> --file /tmp/v.json
          set <path>.append <elem>     Append one element to an array-typed field
                                       (e.g. defaults.agentLoopEntries.append "<id>").
                                       <elem> is the JSON-encoded element, not the
                                       whole array.
          set <path>.remove <elem>     Drop every occurrence of <elem> from an
                                       array-typed field. Returns not_found if
                                       no element matched.
          add <topic> <value-json>     Create a new child in an addable collection
                                       (e.g. providers, groups). The app generates
                                       its UUID (returned in applied[0].new). Same
                                       as `set <topic>.add <value-json>`. Supports
                                       --file like `set`. e.g.
                                       add groups '{"name":"Light","entries":[...]}'
          set-batch                    Read JSON array of {path,value_json} from stdin.
                                       One confirm sheet for the whole batch.
                                       Each item may use the .append/.remove suffix.

        AUDIT:
          audit-list [--limit N] [--scope <topic>]
          audit-get  <audit-id>
          audit-revert <audit-id>      Roll back a previous applied entry.

        FLAGS:
          --session <id>               Tag the audit row with the active session.
          --actor agent|agent-revert   Audit actor (default: agent; agent-revert for
                                       audit-revert). User actors are reserved for
                                       the app's own UI and are recorded as agent.
          --caption <text>             Caption shown above the confirm sheet.
          --help, -h                   Show this help.

        EXIT CODES:
          0    success
          2    invalid args / validation failed
          124  confirmation timed out (120 s)
          125  user rejected
          126  permission denied (master switch off, or hidden field)

        Every write requires user confirmation in-app. The response includes
        a `user_message` field — relay it (or paraphrase) to the user so they
        know how to review or revert via Logs → Config Changes.

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        // Bare `senko-config` lists topics so the agent can discover quickly.
        switch call.subcommand ?? "list-topics" {
        case "list-topics": return listTopics(call)
        case "topic-help": return topicHelp(call)
        case "get": return get(call)
        case "set": return set(call)
        case "add": return add(call)
        case "set-batch": return setBatch(call)
        case "audit-list":
            let limit = call.value("--limit").map { max(1, min(1000, Int(($0 as NSString).intValue))) } ?? 100
            return finish(call, ConfigOffloadBridge.auditList(limit: limit, scope: call.value("--scope")))
        case "audit-get":
            guard call.argv.count >= 3 else { return call.usage("audit-get", "audit-get <audit-id> requires an id.") }
            return finish(call, ConfigOffloadBridge.auditGet(id: call.argv[2]))
        case "audit-revert":
            guard call.argv.count >= 3 else { return call.usage("audit-revert", "audit-revert <audit-id> requires an id.") }
            return finish(call, ConfigOffloadBridge.auditRevert(id: call.argv[2], actorRaw: call.value("--actor") ?? "agent-revert",
                                                                sessionId: call.value("--session"), skipConfirmation: false))
        case let other:
            _ = call.help(help)
            return call.usage(other, "Unknown subcommand '\(other)'. Use --help.")
        }
    }

    private static func listTopics(_ call: NativeToolCall) -> Int32 {
        guard ConfigOffloadBridge.isEnabled() else { return disabled(call) }
        return call.ok("list-topics", ["topics": ConfigOffloadBridge.allTopics()])
    }

    private static func topicHelp(_ call: NativeToolCall) -> Int32 {
        let topic = call.argv.count >= 3 ? call.argv[2] : call.subcommand
        guard let topic, !topic.isEmpty, topic != "topic-help" else {
            return call.usage("topic-help", "topic-help <topic> requires a topic name. Use list-topics to see available topics.")
        }
        guard ConfigOffloadBridge.isEnabled() else { return disabled(call) }
        return call.ok("topic-help", ["topic": topic, "fields": ConfigOffloadBridge.fieldsForTopic(topic)])
    }

    private static func get(_ call: NativeToolCall) -> Int32 {
        guard call.argv.count >= 3 else { return call.usage("get", "get <path> requires a field path.") }
        // 0 means "unset": the bridge fills in the defaults.
        let page = call.value("--page", "-p").map { max(0, ($0 as NSString).integerValue) } ?? 0
        let pageSize = call.value("--page-size", "-s").map { max(0, ($0 as NSString).integerValue) } ?? 0
        return finish(call, ConfigOffloadBridge.readField(path: call.argv[2], filter: call.value("--filter", "-f"),
                                                          page: page, pageSize: pageSize))
    }

    private static func set(_ call: NativeToolCall) -> Int32 {
        guard let value = valueJSON(call, action: "set", usage:
            "set <path> <value-json> requires both arguments (or use: set <path> --file <path-to-value-json>).")
        else { return NativeTool.Exit.invalidArgs }
        return write(call, items: [["path": call.argv[2], "value_json": value]])
    }

    /// `add <topic> <value-json>`: sugar for `set <topic>.add <value-json>`, the
    /// same collection-add path in the bridge (the app generates the child's UUID).
    private static func add(_ call: NativeToolCall) -> Int32 {
        guard let value = valueJSON(call, action: "add", usage:
            "add <topic> <value-json> requires both arguments (or use: add <topic> --file <path-to-value-json>). "
            + "Example: add groups '{\"name\":\"Light\",\"entries\":[...]}'.")
        else { return NativeTool.Exit.invalidArgs }
        return write(call, items: [["path": call.argv[2] + ".add", "value_json": value]])
    }

    /// The value for set/add: argv[3], or the contents of `--file`, which
    /// bypasses the shell's mangling of quotes, backslashes, newlines, `$` and
    /// backticks in large free-text values. Prints the error and returns nil.
    private static func valueJSON(_ call: NativeToolCall, action: String, usage: String) -> String? {
        let file = call.value("--file")
        guard call.argv.count >= 4 || (call.argv.count >= 3 && file != nil) else {
            call.usage(action, usage)
            return nil
        }
        guard let file else { return call.argv[3] }
        let resolved = RustNativeInvocation.current != nil ? call.hostPath(file) : file
        var reason = "unknown error"
        if let resolved {
            do { return try String(contentsOfFile: resolved, encoding: .utf8) } catch { reason = error.localizedDescription }
        }
        call.usage(action, "--file: could not read value from '\(file)': \(reason)")
        return nil
    }

    private static func setBatch(_ call: NativeToolCall) -> Int32 {
        // A JSON array of {path, value_json} on stdin, read to EOF (capped at 1 MB).
        var input = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(call.stdin, &chunk, chunk.count)
            if n <= 0 { break }
            input.append(chunk, count: n)
            if input.count > 1 << 20 { break }
        }
        let parsed = input.isEmpty ? nil : try? JSONSerialization.jsonObject(with: input)
        guard let items = parsed as? [Any] else {
            return call.usage("set-batch", "set-batch expects a JSON array on stdin with elements {\"path\":..., \"value_json\":...}.")
        }
        if items.isEmpty { return call.usage("set-batch", "Empty batch.") }
        if items.count > 50 { return call.usage("set-batch", "Batch capped at 50 items.") }
        return write(call, items: items.map { $0 as? NSDictionary ?? NSDictionary() })
    }

    private static func write(_ call: NativeToolCall, items: [NSDictionary]) -> Int32 {
        finish(call, ConfigOffloadBridge.writeFields(items: items, caption: call.value("--caption"),
                                                     actorRaw: call.value("--actor") ?? "agent",
                                                     sessionId: call.value("--session")))
    }

    private static func disabled(_ call: NativeToolCall) -> Int32 {
        emit(call, ConfigOffloadBridge.disabledErrorEnvelope())
        return exitPermissionDenied
    }

    /// Prints the bridge's envelope as is and maps its `error` to the exit code.
    private static func finish(_ call: NativeToolCall, _ envelope: NSDictionary) -> Int32 {
        emit(call, envelope)
        if envelope["ok"] as? Bool == true { return NativeTool.Exit.success }
        switch envelope["error"] as? String {
        case "permission_denied": return exitPermissionDenied
        case "timeout": return exitTimeout
        case "user_rejected", "all_rejected": return exitUserRejected
        default: return NativeTool.Exit.invalidArgs
        }
    }

    private static func emit(_ call: NativeToolCall, _ envelope: NSDictionary) {
        call.emit(envelope as? [String: Any] ?? [:])
    }
}
