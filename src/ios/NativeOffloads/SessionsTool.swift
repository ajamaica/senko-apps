import Foundation

/// `senko-sessions-cli`: query and send Senko chat sessions through
/// `SessionsOffloadBridge`, which blocks this (guest) thread on ChatStore.
enum SessionsTool {
    static let name = "senko-sessions-cli"

    static let help = """
        senko-sessions-cli - Read and drive Senko's chats from the shell

        USAGE:
          senko-sessions-cli <command> [options]

          Write the command first, then its options. Without a command, list runs.

        COMMANDS:
          list                Recent chats: 50 by default, 100 at most
                              Takes --limit, --ids, --keywords, --start, --end
          search              Search message text across chats
                              Takes --keywords (required), --ids, --start, --end, --limit
          messages            Read one chat's messages
                              Takes --id (required), --offset, --limit, --full, --start,
                              --end
          send "<prompt>"     Start a new chat, or continue one with --session. The
                              prompt is one quoted argument (required)
                              Takes --session, --attach, --model, --source
          retry               Run a user message again
                              Takes --session (required), --message, --attach
          status              Where a chat's reply stands
                              Takes --id (required)
          open <session_id>   Show that chat in the app (--id <session_id> also works)

        OPTIONS:
          --keywords <words>       Words separated by spaces; every word must match
          --ids <id1,id2,...>      list, search: only these chats, separated by commas
          --id <session_id>        messages, status, open: the chat
          --offset <n>             messages: skip the first n messages, counting from 0
                                   (default 0)
          --limit <n>              How many results to return (default 50, at most 100)
          --full                   messages: up to 50000 characters of each message
                                   instead of the first 1000
          --start <YYYY-MM-DD>     Only results from that day on. Also takes an ISO 8601
                                   time or a relative form such as -7d, -2h, -30m
          --end <YYYY-MM-DD>       Only results up to the end of that day
          --session <id>           send: the chat to continue (a new chat without it)
                                   retry: the chat to retry in
          --attach <path>          send, retry: a file to attach; repeat it for several.
                                   For retry the files replace the message's own; without
                                   it they are kept
          --model <entry_id>       send: the model to use instead of the default one. On
                                   an existing chat it becomes that chat's model from
                                   then on
          --source <tag>           send: the source tag stored with a new chat
                                   (default "cli")
          --message <message_id>   retry: the user message to run again (default: the
                                   last one)

        OPTIONS FOR EVERY COMMAND:
          --help, -h               Print this help and exit with status 0; runs nothing else
          --compact                Print the JSON on one line, not indented with sorted keys
          -q, --quiet              Print only "data" ({} if none); on failure only "error"

        RESULTS:
          send returns at once, with status Running or Queued. retry returns once the
          retry is started, with status Retrying; when the chat is still answering it
          first waits up to 30 seconds for it to finish, then gives up with session_busy.
          After either, poll for the reply:
            senko-sessions-cli status --id <session_id>

          A failure of send, retry or status comes back inside "data", as
          {"ok": false, "error": "<code>", ...}, with exit status 0. The codes are
          session_not_found, model_not_found, session_busy, message_not_found,
          send_not_started and session_unavailable. Only open exits with status 2 for a
          chat that does not exist. messages never fails: for an unknown chat id it
          prints an empty page (total 0).

        EXAMPLES:
          senko-sessions-cli list --limit 10
          senko-sessions-cli list --keywords "trip budget" --start 2026-01-01 --end 2026-01-31
          senko-sessions-cli search --keywords "API error" --limit 20
          senko-sessions-cli messages --id <session_id> --offset 50 --full
          senko-sessions-cli send "Summarize the notes from today"
          senko-sessions-cli send "And in one sentence?" --session <session_id>
          senko-sessions-cli send "Review this file" --attach /var/senko/workspace/report.pdf
          senko-sessions-cli retry --session <session_id>
          senko-sessions-cli status --id <session_id>
          senko-sessions-cli open <session_id>

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        switch call.subcommand ?? "list" {
        case "list":
            let data = SessionsOffloadBridge.querySessions(sessionIds: ids(call), keywords: keywords(call),
                                                           startDate: date(call, "--start"), endDate: endDate(call),
                                                           limit: limit(call))
            return call.ok("list", data.object)
        case "search": return search(call)
        case "messages": return messages(call)
        case "send": return send(call)
        case "retry": return retry(call)
        case "status":
            guard let id = call.value("--id"), !id.isEmpty else {
                return usage(call, "status", "--id <session_id> is required for status.")
            }
            return call.ok("status", SessionsOffloadBridge.getSessionStatus(sessionId: id).object)
        case "open": return open(call)
        case let other:
            return usage(call, other, "Unknown command '\(other)'. Valid commands: list, search, messages, send, retry, status, open. "
                         + "Use --help for details.")
        }
    }

    private static func search(_ call: NativeToolCall) -> Int32 {
        guard let keywords = keywords(call) else {
            return usage(call, "search", "--keywords is required for search. Example: senko-sessions-cli search --keywords \"API error\"")
        }
        let data = SessionsOffloadBridge.searchMessages(sessionIds: ids(call), keywords: keywords,
                                                        startDate: date(call, "--start"), endDate: endDate(call),
                                                        limit: limit(call))
        return call.ok("search", data.object)
    }

    private static func messages(_ call: NativeToolCall) -> Int32 {
        guard let id = call.value("--id"), !id.isEmpty else {
            return usage(call, "messages", "--id <session_id> is required. Use 'list' first to find session IDs.")
        }
        let limit = limit(call)
        let offset = max(0, call.value("--offset").map { Int(($0 as NSString).intValue) } ?? 0)
        let data = SessionsOffloadBridge.loadMessages(sessionId: id, offset: offset, limit: limit, full: call.has("--full"),
                                                      startDate: date(call, "--start"), endDate: endDate(call))
        return call.ok("messages", data.object)
    }

    private static func send(_ call: NativeToolCall) -> Int32 {
        guard let prompt = call.positionals.first, !prompt.isEmpty else {
            return usage(call, "send", "send requires a prompt argument. Example: senko-sessions-cli send \"hello\"")
        }
        let source = call.value("--source").flatMap { $0.isEmpty ? nil : $0 } ?? "cli"
        let data = SessionsOffloadBridge.sendPrompt(sessionId: call.value("--session"), prompt: prompt,
                                                    attachmentPaths: attachments(call),
                                                    modelEntryId: call.value("--model"), source: source)
        return call.ok("send", data.object)
    }

    private static func retry(_ call: NativeToolCall) -> Int32 {
        guard let session = call.value("--session"), !session.isEmpty else {
            return usage(call, "retry", "--session <id> is required for retry. Use 'list' first to find a session ID.")
        }
        let data = SessionsOffloadBridge.retryMessage(sessionId: session, messageId: call.value("--message"),
                                                      attachmentPaths: attachments(call))
        return call.ok("retry", data.object)
    }

    /// `open <session_id>`, or `--id <session_id>` like messages/status.
    private static func open(_ call: NativeToolCall) -> Int32 {
        var id = call.positionals.first
        if id?.isEmpty ?? true { id = call.value("--id") }
        guard let id, !id.isEmpty else {
            return usage(call, "open", "open requires a session id. Example: senko-sessions-cli open <session_id>")
        }
        let data = SessionsOffloadBridge.openSession(sessionId: id)
        call.ok("open", data.object)
        // session_not_found exits non-zero so shell pipelines see the failure.
        return !data.succeeded ? NativeTool.Exit.invalidArgs : NativeTool.Exit.success
    }

    // MARK: - Arguments

    private static func usage(_ call: NativeToolCall, _ action: String, _ message: String) -> Int32 {
        _ = call.help(help)
        return call.usage(action, message)
    }

    private static func ids(_ call: NativeToolCall) -> [String]? {
        guard let raw = call.value("--ids"), !raw.isEmpty else { return nil }
        let ids = raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ids.isEmpty ? nil : ids
    }

    private static func keywords(_ call: NativeToolCall) -> [String]? {
        guard let raw = call.value("--keywords"), !raw.isEmpty else { return nil }
        let words = raw.components(separatedBy: " ").filter { !$0.isEmpty }
        return words.isEmpty ? nil : words
    }

    private static func date(_ call: NativeToolCall, _ name: String) -> Date? {
        call.value(name).flatMap(NativeTool.parseDate)
    }

    /// `--end` is inclusive of its whole day.
    private static func endDate(_ call: NativeToolCall) -> Date? {
        date(call, "--end").flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0)?.addingTimeInterval(-1) }
    }

    private static func limit(_ call: NativeToolCall) -> Int {
        guard let raw = call.value("--limit") else { return 50 }
        let value = Int((raw as NSString).intValue)
        return value < 1 ? 50 : min(value, 100)
    }

    /// Every `--attach <path>`. Inside the runtime an unresolvable path becomes
    /// "" (unreadable) rather than a raw guest path on the host filesystem.
    private static func attachments(_ call: NativeToolCall) -> [String] {
        var paths: [String] = []
        let argv = call.argv
        var i = 1
        while i < argv.count - 1 {
            if argv[i] == "--attach" {
                var path = argv[i + 1]
                if !path.isEmpty {
                    if RustNativeInvocation.current != nil { path = call.hostPath(path) ?? "" }
                    paths.append(path)
                }
                i += 1
            }
            i += 1
        }
        return paths
    }
}
