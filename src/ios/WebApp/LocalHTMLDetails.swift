import Foundation

/// Reads only the beginning of a local page; no referenced resource is fetched.
enum WebAppHtmlMetadata {
    struct Parsed {
        let title: String?
        let iconHref: String?
    }

    static func parse(htmlURL: URL, maxBytes: Int = 64 * 1024) -> Parsed {
        guard maxBytes > 0, let stream = try? FileHandle(forReadingFrom: htmlURL) else {
            return Parsed(title: nil, iconHref: nil)
        }
        defer { try? stream.close() }
        guard let bytes = try? stream.read(upToCount: maxBytes),
              let text = String(data: bytes, encoding: .utf8) else { return Parsed(title: nil, iconHref: nil) }
        let title = captures(#"<title\b[^>]*>(.*?)</title>"#, in: text).first.flatMap { clean($0[0]) }
        var apple: String?
        var precomposed: String?
        var ordinary: String?
        for tag in captures(#"(<link[^>]*>)"#, in: text) {
            var attributes: [String: String] = [:]
            for value in captures(#"(?:^|\s)([a-zA-Z_:][a-zA-Z0-9_:.-]*)=(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, in: tag[0]) {
                let key = value[0].lowercased()
                if attributes[key] == nil { attributes[key] = value.dropFirst().first { !$0.isEmpty } ?? "" }
            }
            guard let relation = attributes["rel"]?.lowercased(), let href = attributes["href"].flatMap(clean) else { continue }
            let roles = Set(relation.split(whereSeparator: \.isWhitespace).map(String.init))
            if apple == nil, roles.contains("apple-touch-icon") { apple = href }
            if precomposed == nil, roles.contains("apple-touch-icon-precomposed") { precomposed = href }
            if ordinary == nil, roles.contains("icon") { ordinary = href }
        }
        return Parsed(title: title, iconHref: apple ?? precomposed ?? ordinary)
    }

    private static func clean(_ text: String) -> String? {
        var result = text
        for (encoded, decoded) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " ")] {
            result = result.replacingOccurrences(of: encoded, with: decoded)
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private static func captures(_ pattern: String, in text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let source = text as NSString
        return expression.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
            (1..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
        }
    }
}
