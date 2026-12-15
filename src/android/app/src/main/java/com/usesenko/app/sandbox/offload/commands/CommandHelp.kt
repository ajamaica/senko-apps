package com.usesenko.app.sandbox.offload

// Public CLI help captured from the executable command contract.
internal object CommandHelp {
    val sessions = """
        |senko-sessions-cli - Query historical chat sessions and messages
        |
        |USAGE:
        |  senko-sessions-cli <command> [options]
        |
        |COMMANDS:
        |  list      List recent sessions (default: 50, max: 100)
        |  search    Search message content across sessions (requires --keywords)
        |  messages  Read messages from a specific session (requires --id)
        |
        |OPTIONS:
        |  --keywords <words>    Space-separated keywords (AND logic, required for search)
        |  --ids <id1,id2,...>   Filter by comma-separated session IDs (list/search)
        |  --id <session_id>     Session ID to read messages from (messages)
        |  --full                (messages only) Return full message text up to 50000 chars
        |  --offset <n>          Skip first n messages, 0-based (default: 0)
        |  --start <YYYY-MM-DD>  Filter results after this date (inclusive)
        |  --end <YYYY-MM-DD>    Filter results before this date (inclusive, end of day)
        |  --limit <n>           Max results (default: 50, max: 100)
        |  --help, -h            Show this help message
        |  --compact             Minimize JSON output
        |  -q, --quiet           Output only data field
        |
        |OUTPUT (list):
        |  Each session includes: session_id, title, preview (first user message,
        |  60 chars), source, started_at, last_active, message_count.
        |
        |OUTPUT (search):
        |  Each message includes: session_id, message_id, role, created_at,
        |  snippet (up to 600 chars centered on keyword match).
        |
        |OUTPUT (messages):
        |  Each message includes: message_id, role, created_at, text (up to 600 chars
        |  by default; up to 50000 with --full). Messages longer than the cap carry
        |  "truncated": true. Response also includes: session_id, offset, limit, full,
        |  max_chars, total (total message count).
        |
        |WORKFLOW:
        |  1. Use 'list' or 'list --keywords <topic>' to find relevant sessions
        |  2. Use 'search --keywords <terms>' to find specific messages
        |  3. Use 'messages --id <session_id>' to read a conversation
        |  4. Use --offset to paginate through long conversations
        |
        |EXAMPLES:
        |  senko-sessions-cli list
        |  senko-sessions-cli list --limit 10
        |  senko-sessions-cli list --keywords python flask
        |  senko-sessions-cli list --start 2025-01-01 --end 2025-03-31
        |  senko-sessions-cli search --keywords "API error" --limit 20
        |  senko-sessions-cli search --keywords deploy --ids abc123,def456
        |  senko-sessions-cli messages --id <session_id>
        |  senko-sessions-cli messages --id <session_id> --full
        |  senko-sessions-cli messages --id <session_id> --offset 20 --limit 10
    """.trimMargin() + "\n"

    val speak = """
        |android-speak — speak text aloud via Android TTS
        |
        |Usage:
        |  android-speak <command> [options]
        |
        |COMMANDS:
        |  speak       Synthesize speech from text
        |  voices      List available voices
        |  stop        Stop current speech
        |
        |COMMON OPTIONS:
        |  --help, -h           Show this help message
        |  --compact            Minimize JSON output
        |  -q, --quiet          Output only data field
        |
        |SPEAK OPTIONS:
        |  --text <string>      Text to speak (positional also accepted)
        |  --voice <tag>        BCP-47 language tag (e.g. en-US, zh-CN)
        |  --rate <0.1-3.0>     Speech rate (default: 1.0)
        |  --pitch <0.5-2.0>    Pitch multiplier (default: 1.0)
        |  --volume <0.0-1.0>   Volume (default: 1.0)
        |
        |VOICES OPTIONS:
        |  --language <prefix>  Filter by language prefix (e.g. "en")
        |
        |EXAMPLES:
        |  android-speak speak "Hello world"
        |  android-speak speak --text "Bonjour" --voice fr-FR --rate 0.5
        |  android-speak voices --language en
        |  android-speak stop
        |
        |Returns structured JSON on errors:
        |  {"error":"tts_unavailable","message":"...","available_engines":[...]}
    """.trimMargin() + "\n"

    val debug = """
        |senko-debug — CLI for the in-app DebugServer JSON-RPC (debug builds only)
        |
        |Usage:
        |  senko-debug <subcommand> [options]
        |
        |SUBCOMMANDS:
        |  discover                           List all registered RPC methods (rpc.discover)
        |  appInfo                            Show platform / SDK / build info (debug.appInfo)
        |  screenshot [--scale N]             Capture foreground Activity (debug.screenshot)
        |
        |  ls [path] [--recursive] [--maxDepth N]
        |                                     List a path inside the guest runtime rootfs (debug.ls)
        |  read <path> [--offset N] [--limit N] [--base64]
        |                                     Read a file from guest runtime rootfs (debug.readFile)
        |  write <path> --content <text> [--encoding utf8|base64]
        |                                     Write a file inside guest runtime rootfs (debug.writeFile)
        |  exec <command...>                  Run a shell command via debug.shellExecute
        |
        |Android-only (DEBUG_ONLY_METHODS in DebugMethodRegistry):
        |  shizuku <argv...>                  Invoke android-shizuku-cli (debug.shizuku.exec)
        |  model-use <argv...>                Invoke senko-model-use (debug.modelUse.exec)
        |
        |Escape hatch (for any method not listed above):
        |  call <method> [--params '<json>']  Invoke an arbitrary registered method
        |
        |GLOBAL OPTIONS:
        |  --help, -h                         Show this help
        |  --compact                          Minimize JSON output
        |  -q, --quiet                        Output only the data/error field of the
        |                                     iOS-style envelope (when present)
        |
        |EXAMPLES:
        |  senko-debug discover
        |  senko-debug appInfo
        |  senko-debug ls /sdcard --recursive --maxDepth 2
        |  senko-debug read /etc/passwd --offset 0 --limit 100
        |  senko-debug exec uname -a
        |  senko-debug call debug.logs.list --params '{}'
        |
        |The handler talks to 127.0.0.1:5321 (DebugServer). If the server
        |isn't running you'll see `debug_server_unreachable` — Release builds don't
        |ship this command at all.
    """.trimMargin() + "\n"

    val ttsUnavailable = "No usable text-to-speech engine is installed on this device (common on Huawei HMS-only devices and some stripped China ROMs). Ask the user to install a TTS engine — on most devices 'Google Text-to-speech' from the Play Store or an OEM equivalent works."
}
