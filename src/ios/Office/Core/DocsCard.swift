import Foundation

/// The `document` card: the fence `senko-docs` prints and its parsing
/// (src/shared/blocks/document/README.md). Android mirror: office/core/DocsCard.kt.
enum DocsCard {
    static let language = "document"
    static let maxBytes = 4096
    static let maxTitle = 120
    static let maxPreview = 280
    static let maxWords = 2_147_483_647
    static let folder = "/var/senko/shared/Documents/"
    static let linkPrefix = "senko://shared/Documents/"

    struct Card: Equatable {
        var path: String
        var title: String
        var preview: String?
        var words: Int?

        /// The file name `F` after the Documents folder.
        var fileName: String { String(path.dropFirst(DocsCard.folder.count)) }
        /// What Open passes to `openURL`.
        var link: String { DocsCard.linkPrefix + DocsCard.percentEncoded(fileName) }
    }

    // MARK: - The fence

    /// The whole fence, keys in the order v, path, title, preview, words, from the body's plain text
    /// as the Rust core gives it (`plainText` of WD_OUTLINE and the AI edits).
    static func fence(path: String, title: String, plainText text: String) -> String {
        var title = trimmed(cut(trimmed(title), maxTitle))
        if title.isEmpty { title = stem(String(path.split(separator: "/", omittingEmptySubsequences: false).last ?? "")) }
        let preview = trimmed(cut(trimmed(text), maxPreview))
        var json = "{\"v\":1,\"path\":\"\(quoted(path))\",\"title\":\"\(quoted(title))\""
        if !preview.isEmpty { json += ",\"preview\":\"\(quoted(preview))\"" }
        json += ",\"words\":\(words(plainText: text))}"
        return "```\(language)\n\(json)\n```"
    }

    /// Tokens of `text` separated by `White_Space`.
    static func words(plainText text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if isWhiteSpace(scalar) {
                inWord = false
            } else if !inWord {
                inWord = true
                count += 1
            }
        }
        return count
    }

    // MARK: - Parsing

    /// The card, or nil when the body breaks a rule (it then renders as a code block).
    static func parse(_ body: String) -> Card? {
        guard body.utf8.count <= maxBytes,
              let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        else { return nil }
        if let v = object["v"] {
            guard !isBoolean(v), let number = v as? NSNumber, number.doubleValue == 1 else { return nil }
        }
        guard let path = object["path"] as? String, let name = fileName(path) else { return nil }
        var title = (object["title"] as? String).map { cut(trimmed($0), maxTitle) } ?? ""
        if title.isEmpty { title = stem(name) }
        let preview = (object["preview"] as? String).map { cut(trimmed($0), maxPreview) }
        var words: Int?
        if let value = object["words"], !isBoolean(value), let number = value as? NSNumber,
           CFGetTypeID(number) == CFNumberGetTypeID(), !CFNumberIsFloatType(number),
           (0...Int64(maxWords)).contains(number.int64Value) {
            words = Int(number.int64Value)
        }
        return Card(path: path, title: title, preview: preview?.isEmpty == false ? preview : nil, words: words)
    }

    /// The file name of a card path, or nil when the path isn't a `.docx` directly in the Documents folder.
    static func fileName(_ path: String) -> String? {
        guard path.hasPrefix(folder) else { return nil }
        let name = String(path.dropFirst(folder.count))
        guard !name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\0" }), hasDocxExtension(name) else { return nil }
        let stem = stem(name)
        return stem.isEmpty || stem == "." || stem == ".." ? nil : name
    }

    // MARK: - Shared helpers

    static func hasDocxExtension(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard scalars.count >= 5 else { return false }
        return String(String.UnicodeScalarView(scalars.suffix(5))).lowercased() == ".docx"
    }

    /// The name without a trailing `.docx` (any case).
    static func stem(_ name: String) -> String {
        guard hasDocxExtension(name) else { return name }
        return String(String.UnicodeScalarView(name.unicodeScalars.dropLast(5)))
    }

    /// Every UTF-8 byte outside the RFC 3986 unreserved characters as `%XX`.
    static func percentEncoded(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
                out.unicodeScalars.append(Unicode.Scalar(byte))
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// Unicode NFC.
    static func precomposed(_ text: String) -> String { text.precomposedStringWithCanonicalMapping }

    /// Unicode `White_Space`.
    static func isWhiteSpace(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: true
        default: false
        }
    }

    static func trimmed(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.firstIndex(where: { !isWhiteSpace($0) }),
              let last = scalars.lastIndex(where: { !isWhiteSpace($0) }) else { return "" }
        return String(String.UnicodeScalarView(scalars[first...last]))
    }

    /// The first `limit` code points.
    static func cut(_ text: String, _ limit: Int) -> String {
        text.unicodeScalars.count <= limit ? text : String(String.UnicodeScalarView(text.unicodeScalars.prefix(limit)))
    }

    /// JSON string content: `"`, `\` and control characters escaped; everything else raw.
    static func quoted(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out.append(contentsOf: #"\""#.unicodeScalars)
            case "\\": out.append(contentsOf: #"\\"#.unicodeScalars)
            case "\u{08}": out.append(contentsOf: #"\b"#.unicodeScalars)
            case "\u{0C}": out.append(contentsOf: #"\f"#.unicodeScalars)
            case "\n": out.append(contentsOf: #"\n"#.unicodeScalars)
            case "\r": out.append(contentsOf: #"\r"#.unicodeScalars)
            case "\t": out.append(contentsOf: #"\t"#.unicodeScalars)
            case _ where scalar.value < 0x20: out.append(contentsOf: String(format: "\\u%04x", scalar.value).unicodeScalars)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    private static func isBoolean(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }
}
