import Foundation

/// `senko-docs`, `senko-images` and `senko-sheets`: the Office agent tools.
/// Each command runs in its bridge (`DocsOffloadBridge`, `ImagesOffloadBridge`,
/// `SheetsOffloadBridge`), which also resolves the files the arguments name.
/// This file handles senko-wait checks and writes the output.
enum DocsTool {
    static let name = "senko-docs"

    static func run(_ call: NativeToolCall) -> Int32 {
        if let refused = refuseInBackgroundCheck(call, label: name) { return refused }
        let result = DocsOffloadBridge.run(args: Array(call.argv.dropFirst()), fsContext: fsContext)
        if let help = result["help"] as? String { return call.help(help) }
        return output(call, result)
    }

    /// An output flag before `--` (B.13: after it, every argument is positional).
    static func hasOutputFlag(_ call: NativeToolCall, _ flags: String...) -> Bool {
        for arg in call.argv.dropFirst() {
            if arg == "--" { return false }
            if flags.contains(arg) { return true }
        }
        return false
    }

    /// A senko-wait background check may use the Office tools only when they are
    /// set to "Allow". `refuseInBackgroundCheck()` reads an unset level as Allow,
    /// but these tools default to Ask Once.
    static func refuseInBackgroundCheck(_ call: NativeToolCall, label: String, code: String = NativeTool.ErrorCode.authorizationDenied.rawValue,
                                        exit: Int32 = NativeTool.Exit.authDenied) -> Int32? {
        if UserDefaults.standard.object(forKey: "offloadPermission.\(call.tool)") == nil,
           RustNativeInvocation.current?.backgroundCheck == true {
            let failure: [String: Any] = [
                "ok": false, "tool": call.tool, "action": call.subcommand ?? "unknown",
                "error": ["code": code,
                          "message": "\(label) is not allowed in a senko-wait background check (its permission is not \"Allow\")."],
                "timestamp": NativeTool.format(Date()),
            ]
            call.write(NativeTool.render(failure, compact: hasOutputFlag(call, "--compact"),
                                         quiet: hasOutputFlag(call, "-q", "--quiet")), to: call.stdout)
            return exit
        }
        return call.refuseInBackgroundCheck()
    }

    /// Like `NativeToolCall.emit`, but `/` is never escaped (links and paths stay copyable).
    static func output(_ call: NativeToolCall, _ result: NSDictionary) -> Int32 {
        let text = DocsOffloadBridge.outputText(result["json"] as? NSDictionary ?? [:],
                                                compact: hasOutputFlag(call, "--compact"),
                                                quiet: hasOutputFlag(call, "-q", "--quiet"))
        call.write(text, to: call.stdout)
        return (result["exit"] as? NSNumber)?.int32Value ?? 0
    }

    static var fsContext: UInt64 { RustNativeInvocation.current?.fsContext ?? 0 }
}

/// `senko-images`: layered image documents.
enum ImagesAgentTool {
    static let name = "senko-images"

    static func run(_ call: NativeToolCall) -> Int32 {
        if let refused = DocsTool.refuseInBackgroundCheck(call, label: name) { return refused }
        let result = ImagesOffloadBridge.run(args: Array(call.argv.dropFirst()), fsContext: DocsTool.fsContext)
        if let help = result["help"] as? String { return call.help(help) }
        return DocsTool.output(call, result)
    }
}

/// `senko-sheets`: spreadsheets in the Documents folder (R4).
enum SheetsTool {
    static let name = "senko-sheets"

    static func run(_ call: NativeToolCall) -> Int32 {
        // agent.md: a denied permission is `permission`, exit 1.
        if let refused = DocsTool.refuseInBackgroundCheck(call, label: name, code: "permission", exit: 1) { return refused }
        let input = readsStdin(call) ? call.readStdin() : nil
        let result = SheetsOffloadBridge.run(args: Array(call.argv.dropFirst()), stdin: input, fsContext: DocsTool.fsContext)
        if let help = result["help"] as? String {
            // agent.md: the help block byte for byte, on stdout (it already ends in a line feed).
            var bytes = Array(help.utf8)
            _ = Darwin.write(call.stdout, &bytes, bytes.count)
            return NativeTool.Exit.success
        }
        return DocsTool.output(call, result)
    }

    /// `edit` and `create` take their commands on stdin when `--commands` is missing or `-`.
    private static func readsStdin(_ call: NativeToolCall) -> Bool {
        let args = Array(call.argv.dropFirst())
        guard let command = args.first(where: { !$0.hasPrefix("-") }), command == "edit" || command == "create" else { return false }
        for (i, arg) in args.enumerated() {
            if arg == "--" { break }
            if arg.hasPrefix("--commands-file") { return false }
            if arg.hasPrefix("--commands=") { return arg.dropFirst("--commands=".count) == "-" }
            if arg == "--commands" { return i + 1 >= args.count || args[i + 1] == "-" }
        }
        return true
    }
}
