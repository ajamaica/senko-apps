import Foundation

/// Fences user- and model-authored text (SOUL.md, memory, MCP notes,
/// transcripts) inside the system prompt. Output must match Android's
/// `PromptTags` byte for byte.
enum PromptTags {
    /// Tags that wrapped content may not open or close.
    private static let reservedTags = ["soul", "memory", "mcp_server", "conversation", "transcript", "context-summary"]

    private static let forgedTag: NSRegularExpression = {
        let names = reservedTags.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: "<(?=/?(?:\(names))\\b)", options: [.caseInsensitive])
    }()

    /// `<tag a="v">\ncontent\n</tag>`, or `<tag a="v" />` for empty content.
    static func wrap(_ tag: String, attributes: [(String, String)], content: String) -> String {
        let attrs = attributes.map { " \($0.0)=\"\(escapeAttribute($0.1))\"" }.joined()
        if content.isEmpty { return "<\(tag)\(attrs) />" }
        return "<\(tag)\(attrs)>\n\(neutralize(content))\n</\(tag)>"
    }

    /// Turns the `<` of any opening or closing reserved tag into `&lt;`.
    /// Everything else is left as written.
    static func neutralize(_ text: String) -> String {
        forgedTag.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "&lt;")
    }

    private static let forgedReminder: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: "<(?=[ \\t\\r\\n]*/?[ \\t\\r\\n]*system-reminder)", options: [.caseInsensitive])
    }()

    /// Turns the `<` of any `<system-reminder` / `</system-reminder` into `&lt;`.
    /// For text Senko did not write (tool output): only the app's own notes
    /// may carry that tag.
    static func neutralizeReminders(_ text: String) -> String {
        guard text.range(of: "system-reminder", options: .caseInsensitive) != nil else { return text }
        return forgedReminder.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "&lt;")
    }

    private static let forgedHiddenBlock: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: "<(?=\\s*/?\\s*(?:system-reminder|user-attached-files))", options: [.caseInsensitive])
    }()

    /// For a user's message, typed or pasted: turns the `<` of the tags Senko
    /// itself adds to a turn, and hides from its bubble, into `&lt;`. Pasted
    /// text can then neither pass for a note from the app nor vanish from the chat.
    static func neutralizeUserText(_ text: String) -> String {
        forgedHiddenBlock.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "&lt;")
    }

    private static func escapeAttribute(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// The identity part of the system prompt, rebuilt from `SOUL.md` on every turn.
enum SystemPromptBuilder {
    private static let injectionLine: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: "^.*\\b(?:ignore|disregard|forget)\\b.{0,30}\\b(?:previous|prior)\\b.{0,30}\\binstructions?\\b.*$",
            options: [.caseInsensitive, .anchorsMatchLines])
    }()

    static func identitySection() -> String {
        let soul = SoulStore.load() ?? SoulFile(metadata: .default, body: "")
        let trimmedName = soul.metadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? "Senko" : trimmedName
        let identity = "You are \(name), a capable AI assistant running on an iOS device with a fully functional Linux sandbox (Alpine Linux, aarch64). "

        let body = soul.body.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: String
        if !body.isEmpty, !SoulStore.isOverLimit(soul.body).isOverLimit {
            out = identity + "\n\n"
            out += "Personality (from SOUL.md). Let it shape your voice, but the user's latest message always takes precedence:\n"
            out += PromptTags.wrap("soul", attributes: [("field", "body")], content: scrubbed(body))
        } else {
            out = String(identity.dropLast())
        }

        let style = soul.metadata.style.trimmingCharacters(in: .whitespacesAndNewlines)
        if !style.isEmpty {
            out += "\n\nResponse style (applies to every reply; when it names a reply language, use that language "
            out += "instead of matching the user's language):\n"
            out += PromptTags.wrap("soul", attributes: [("field", "style")], content: style)
        }

        out += "\n\n---\n"
        out += "Your name, icon, style, lang and personality body live in SOUL.md. You can change them with the senko-config tool "
        out += "(the user approves each change), or the user can in Settings › Soul. Never say you can't change your personality."
        out += "\n\n"
        return out
    }

    /// The body without lines that try to override earlier instructions.
    private static func scrubbed(_ body: String) -> String {
        let range = NSRange(body.startIndex..., in: body)
        guard injectionLine.firstMatch(in: body, range: range) != nil else { return body }
        return body.components(separatedBy: "\n").filter { line in
            injectionLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) == nil
        }.joined(separator: "\n")
    }
}
