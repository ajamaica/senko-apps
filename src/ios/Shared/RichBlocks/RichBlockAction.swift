import Foundation

/// What a card asks the chat to do. Contract: src/shared/blocks/README.md ("Card actions").
enum RichBlockAction: Equatable {
    case sendPrompt(String)
    case runCommand(command: String, args: [String])
    case openURL(URL)
    /// The chat's own browser, with the person in control; never an outside one.
    case openInBrowser(URL)
}

struct RichBlockActionRequest: Equatable {
    var messageId: UUID
    /// Lower-cased fence language of the card making the request.
    var language: String
    var action: RichBlockAction
    /// The user tapped "Enable actions" on a card loaded from history.
    var userEnabledActions: Bool = false
}

enum RichBlockActionResult: Equatable {
    case sent
    case opened
    case commandOutput(output: String, exitCode: Int)
    case rejected(String)
}

/// language → command → allowed first arguments.
typealias RichBlockAllowlist = [String: [String: Set<String>]]

enum RichBlockCommandPolicy {
    /// Shipped entries; see src/shared/blocks/README.md ("Allowlist").
    static let allowlist: RichBlockAllowlist = [
        "agenda": ["apple-calendar": ["create"]],         // "Add to Calendar" on a draft event
        "checklist": ["apple-reminders": ["complete"]],   // tick / untick (--undo) a Reminder
        "home": ["apple-homekit": ["set", "trigger"]],    // accessory controls and scenes
    ]

    /// The shell line to run, or nil when the command is not allowed for this block.
    static func shellLine(language: String, command: String, args: [String],
                          allowlist: RichBlockAllowlist = allowlist) -> String? {
        guard let sub = args.first, allowlist[language]?[command]?.contains(sub) == true,
              !args.contains(where: { $0.contains("\u{0}") }) else { return nil }
        return ([command] + args).map(quote).joined(separator: " ")
    }

    private static let bare = try! NSRegularExpression(pattern: "^[A-Za-z0-9_./:=@%+-]+\\z")

    static func quote(_ arg: String) -> String {
        let range = NSRange(arg.startIndex..., in: arg)
        if bare.firstMatch(in: arg, range: range) != nil { return arg }
        return "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Notes about card actions, prefixed to the next user message so the model sees them.
enum RichBlockNotes {
    /// Longest note, in Unicode scalars; longer command lines are cut and end with "…".
    static let maxNoteLength = 300

    /// `[Card action] ran <line> (exit <code>)`, always one line: control characters in `line`
    /// are escaped (\n, \r, \t, others as \u{XX}) so block content can't fake extra note lines.
    static func cardAction(line: String, exitCode: Int) -> String {
        let prefix = "[Card action] ran ", suffix = " (exit \(exitCode))"
        let escaped = escape(line).unicodeScalars
        let room = maxNoteLength - prefix.unicodeScalars.count - suffix.unicodeScalars.count
        var body = String.UnicodeScalarView()
        if escaped.count <= room {
            body = escaped
        } else {
            body.append(contentsOf: escaped.prefix(room - 1))
            body.append("…")
        }
        return prefix + String(body) + suffix
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x00..<0x20, 0x7F...0x9F, 0x2028, 0x2029:
                out += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func prefixed(_ text: String, notes: [String]) -> String {
        notes.isEmpty ? text : notes.joined(separator: "\n") + "\n\n" + text
    }
}
