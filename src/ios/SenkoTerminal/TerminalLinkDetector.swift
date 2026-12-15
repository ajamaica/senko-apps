import Foundation

/// Finds web links in rendered terminal text.
///
/// Only `http` and `https` links written with their scheme are linked, so
/// file names such as `main.rs` or `README.md` are not. A newline with a URL
/// character on both sides is read as a soft wrap: a URL that fills a row and
/// continues on the next one becomes a single link.
enum TerminalLinkDetector {
    struct Link: Equatable {
        /// Range in the scanned text, including any soft-wrap newlines.
        var range: NSRange
        var url: URL
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// ASCII letters, digits and ``-._~:/?#[]@!$&'()*+,;=%``.
    static func isURLCharacter(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: return true
        default: return urlPunctuation.contains(unit)
        }
    }

    private static let urlPunctuation: Set<UInt16> = Set("-._~:/?#[]@!$&'()*+,;=%".utf16)

    static func links(in text: String) -> [Link] {
        guard let detector, text.range(of: "http", options: .caseInsensitive) != nil else { return [] }
        let units = Array(text.utf16)
        // Joined text without soft-wrap newlines, and where each of its UTF-16
        // units came from in `text`.
        var joined: [UInt16] = []
        var origin: [Int] = []
        joined.reserveCapacity(units.count)
        origin.reserveCapacity(units.count)
        for (i, unit) in units.enumerated() {
            if unit == 0x0A, i > 0, i + 1 < units.count,
               isURLCharacter(units[i - 1]), isURLCharacter(units[i + 1]) {
                continue
            }
            joined.append(unit)
            origin.append(i)
        }
        let joinedString = String(utf16CodeUnits: joined, count: joined.count)
        let matches = detector.matches(in: joinedString, range: NSRange(location: 0, length: joined.count))
        var out: [Link] = []
        for match in matches {
            guard let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  match.range.length > 0, match.range.upperBound <= origin.count else { continue }
            let matched = joinedString.utf16.dropFirst(match.range.location).prefix(5)
            guard String(decoding: matched, as: UTF16.self).lowercased().hasPrefix("http") else { continue }
            let start = origin[match.range.location]
            let end = origin[match.range.upperBound - 1] + 1
            out.append(Link(range: NSRange(location: start, length: end - start), url: url))
        }
        return out
    }
}
