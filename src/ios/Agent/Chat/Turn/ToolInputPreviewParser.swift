import Foundation

/// Reads tool-call input while it streams, to show and announce what a tool
/// is about to do before its JSON has finished arriving.
///
/// Pure and nonisolated: the stream processor calls it off the main actor on
/// every input delta, so the scanner works on UTF-8 bytes and allocates only
/// the value it returns.
enum ToolInputPreviewParser {

    // MARK: Partial JSON

    /// The string value of `key` in `json`, which may stop at any byte.
    ///
    /// Matches the first `"key":` (no space before the colon), skips spaces,
    /// and decodes the string that follows up to its closing quote or the end
    /// of the input. Nil when the key hasn't arrived yet, or its value isn't a
    /// string. The match is textual, so a key inside a nested object counts.
    static func stringValue(forKey key: String, in json: String) -> String? {
        let bytes = Array(json.utf8)
        let pattern = [ASCII.quote] + Array(key.utf8) + [ASCII.quote, ASCII.colon]
        guard let keyEnd = firstEnd(of: pattern, in: bytes) else { return nil }

        var cursor = keyEnd
        while cursor < bytes.count, bytes[cursor] == ASCII.space { cursor += 1 }
        guard cursor < bytes.count, bytes[cursor] == ASCII.quote else { return nil }
        return PartialStringDecoder(bytes: bytes, start: cursor + 1).decode()
    }

    /// The index just past the first occurrence of `pattern` in `bytes`.
    private static func firstEnd(of pattern: [UInt8], in bytes: [UInt8]) -> Int? {
        guard bytes.count >= pattern.count else { return nil }
        for start in 0...(bytes.count - pattern.count)
        where bytes[start] == pattern[0] && bytes[start..<(start + pattern.count)].elementsEqual(pattern) {
            return start + pattern.count
        }
        return nil
    }

    // MARK: Previews

    /// The tool card's line while the input streams, and the model's
    /// `tool_title` when it has arrived.
    ///
    /// `preview` stays nil until the tool's main argument has started, and the
    /// caller then keeps what the card already shows. Showing the raw JSON
    /// instead would flash `{"tool_title":…}` in the terminal preview.
    static func streamingPreview(tool name: String, json: String) -> (preview: String?, description: String?) {
        let value = { (key: String) in stringValue(forKey: key, in: json) }
        return (streamingLine(tool: name, value: value), value("tool_title"))
    }

    private static func streamingLine(tool name: String, value: (String) -> String?) -> String? {
        switch name {
        case "shell_execute":
            return value("command")
        case "file_read":
            return value("path").map { "Reading \($0)..." }
        case "file_write":
            return writeLine(path: value("path"), content: value("content"))
        case "file_edit":
            // No "Editing..." without a path: between fields it would replace a
            // better line already on the card.
            return value("path").map { "Editing \($0)..." }
        case "browser_use":
            guard let action = value("action") else { return nil }
            let target = value("url") ?? value("selector")
            return "Browser: \(action)" + (target.map { " \($0)" } ?? "")
        case "read_image":
            return value("path").map { "Reading image \($0)..." }
        default:
            return nil
        }
    }

    /// The file_write line. Past 100 bytes of content it shows how much has
    /// been received.
    private static func writeLine(path: String?, content: String?) -> String? {
        guard path != nil || content != nil else { return nil }
        let received = content.map(\.utf8.count).flatMap { $0 > 100 ? formatBytes($0) : nil }
        switch (path, received) {
        case let (path?, size?): return "Writing \(path)  (\(size) received)"
        case let (path?, nil): return "Writing \(path)..."
        case let (nil, size?): return "Writing...  (\(size) received)"
        case (nil, nil): return "Writing..."
        }
    }

    /// The tool card's line once the call's arguments are complete.
    static func completedPreview(tool name: String, args: [String: Any]) -> String {
        if name == "shell_execute" { return "Executing..." }
        guard let (verb, key) = completedVerbs[name] else { return "Tool: \(name)" }
        return "\(verb) \((args[key] as? String) ?? "?")..."
    }

    private static let completedVerbs: [String: (verb: String, key: String)] = [
        "file_read": ("Reading", "path"),
        "file_write": ("Writing", "path"),
        "file_edit": ("Editing", "path"),
        "browser_use": ("Browser:", "action"),
        "read_image": ("Reading image", "path"),
    ]

    // MARK: Spoken announcement

    /// What read-aloud says when a tool starts, e.g. "Reading file: notes.md".
    ///
    /// Chinese when the model's title has Han characters, English otherwise.
    /// The detail is the title when there is one, else the tool's own argument:
    /// a file name for paths, a clipped command or action, or the tool name.
    static func announcement(tool name: String, args: [String: Any], title: String?) -> String {
        let chinese = title?.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let phrase = announcements[name] ?? Announcement(english: "Running", chinese: "正在执行", detail: .toolName)

        let detail: String
        if let clippedTitle = clip(title) {
            detail = clippedTitle
        } else {
            switch phrase.detail {
            case .clipped(let key): detail = clip(args[key] as? String) ?? ""
            case .fileName(let key): detail = fileName(args[key] as? String, chinese: chinese)
            case .toolName: detail = name
            }
        }
        return chinese ? "\(phrase.chinese):\(detail)" : "\(phrase.english): \(detail)"
    }

    private struct Announcement {
        enum Detail {
            case clipped(String)
            case fileName(String)
            case toolName
        }
        let english: String
        let chinese: String
        let detail: Detail
    }

    private static let announcements: [String: Announcement] = [
        "shell_execute": Announcement(english: "Executing script", chinese: "正在执行脚本", detail: .clipped("command")),
        "file_read": Announcement(english: "Reading file", chinese: "正在读取文件", detail: .fileName("path")),
        "file_write": Announcement(english: "Writing file", chinese: "正在写入文件", detail: .fileName("path")),
        "file_edit": Announcement(english: "Editing file", chinese: "正在编辑文件", detail: .fileName("path")),
        "browser_use": Announcement(english: "Using browser", chinese: "正在操作浏览器", detail: .clipped("action")),
        "read_image": Announcement(english: "Reading image", chinese: "正在读取图片", detail: .fileName("path")),
    ]

    private static let announcementDetailLimit = 40

    /// Trimmed and cut to 40 characters with an ellipsis; nil when blank.
    private static func clip(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        guard trimmed.count > announcementDetailLimit else { return trimmed }
        return String(trimmed.prefix(announcementDetailLimit)) + "…"
    }

    private static func fileName(_ path: String?, chinese: Bool) -> String {
        guard let path, !path.isEmpty else { return chinese ? "文件" : "a file" }
        return (path as NSString).lastPathComponent
    }

    // MARK: Sizes

    /// "512 B", "1.5 KB", "2.0 MB".
    static func formatBytes(_ bytes: Int) -> String {
        guard bytes >= 1024 else { return "\(bytes) B" }
        let kilobytes = Double(bytes) / 1024
        guard kilobytes >= 1024 else { return String(format: "%.1f KB", kilobytes) }
        return String(format: "%.1f MB", kilobytes / 1024)
    }
}

private enum ASCII {
    static let quote: UInt8 = 0x22
    static let colon: UInt8 = 0x3A
    static let space: UInt8 = 0x20
    static let backslash: UInt8 = 0x5C
    static let u: UInt8 = 0x75
}

/// Decodes a JSON string body from `start` (just past its opening quote) to
/// the closing quote, or to the end of a value that is still streaming.
///
/// An escape cut off by the end of the input is dropped rather than shown
/// half-written. Unknown escapes and malformed `\u` sequences are kept as
/// written.
private struct PartialStringDecoder {
    let bytes: [UInt8]
    let start: Int

    private static let simpleEscapes: [UInt8: UInt8] = [
        0x6E: 0x0A, // \n
        0x74: 0x09, // \t
        0x72: 0x0D, // \r
        0x22: 0x22, // \"
        0x5C: 0x5C, // \\
        0x2F: 0x2F, // \/
        0x62: 0x08, // \b
        0x66: 0x0C, // \f
    ]

    func decode() -> String {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count - start)
        var i = start
        scan: while i < bytes.count {
            let byte = bytes[i]
            if byte == ASCII.quote { break }
            guard byte == ASCII.backslash else {
                out.append(byte)
                i += 1
                continue
            }

            i += 1
            guard i < bytes.count else { break }
            let escaped = bytes[i]
            if let plain = Self.simpleEscapes[escaped] {
                out.append(plain)
            } else if escaped == ASCII.u {
                switch unicodeEscape(at: i) {
                case .incomplete:
                    break scan
                case .malformed:
                    out.append(contentsOf: [ASCII.backslash, ASCII.u])
                case let .decoded(scalar, lastHexDigit):
                    if let scalar { UTF8.encode(scalar) { out.append($0) } }
                    i = lastHexDigit
                case let .surrogatePair(scalar, resumeAt):
                    UTF8.encode(scalar) { out.append($0) }
                    // The pair's resume point is its last hex digit, which is
                    // then copied as text: long-standing behaviour, kept as is.
                    i = resumeAt
                    continue scan
                }
            } else {
                out.append(contentsOf: [ASCII.backslash, escaped])
            }
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private enum UnicodeEscape {
        /// Fewer than four hex digits have arrived.
        case incomplete
        case malformed
        /// One `\uXXXX`; the scalar is nil for a lone surrogate.
        case decoded(Unicode.Scalar?, lastHexDigit: Int)
        case surrogatePair(Unicode.Scalar, resumeAt: Int)
    }

    /// Reads the escape whose `u` is at `u`.
    private func unicodeEscape(at u: Int) -> UnicodeEscape {
        guard u + 4 < bytes.count else { return .incomplete }
        guard let unit = hex4(at: u + 1) else { return .malformed }
        if (0xD800...0xDBFF).contains(unit),
           u + 10 < bytes.count, bytes[u + 5] == ASCII.backslash, bytes[u + 6] == ASCII.u,
           let low = hex4(at: u + 7), (0xDC00...0xDFFF).contains(low),
           let pair = Unicode.Scalar(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)) {
            return .surrogatePair(pair, resumeAt: u + 10)
        }
        return .decoded(Unicode.Scalar(unit), lastHexDigit: u + 4)
    }

    private func hex4(at offset: Int) -> UInt32? {
        var value: UInt32 = 0
        for byte in bytes[offset..<(offset + 4)] {
            guard let digit = Self.hexDigit(byte) else { return nil }
            value = value << 4 | digit
        }
        return value
    }

    private static func hexDigit(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 0x30...0x39: return UInt32(byte - 0x30)
        case 0x41...0x46: return UInt32(byte - 0x41 + 10)
        case 0x61...0x66: return UInt32(byte - 0x61 + 10)
        default: return nil
        }
    }
}
