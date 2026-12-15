import Foundation

/// What may be shown or logged of text that can carry a secret: an address, a
/// credential, a provider's error answer. Text in, text out; nothing here reads
/// a store or keeps what it was given.
///
/// The rules are Android's (`util/SecretRedaction.kt`):
/// - an address keeps its scheme, host, port and path; user-info becomes the
///   mark and `@`; every query value and the fragment become the mark, and so
///   does a long query parameter without a value; parameter names stay;
/// - a credential is masked where it can be told from other words: the rest
///   of an `Authorization:` line; the word after `Bearer` or `Basic`, however
///   short, and after `Token`, `ApiKey`, `Api-Key` or `Digest` when it is long
///   enough to be one; the value of a JSON field (also one written inside a
///   JSON string, `\"name\":\"value\"`), a `Name: value` header or a
///   `name=value` pair whose name has a segment that says key, token, secret,
///   password, auth, cookie, session, credential or signature (a whole segment:
///   `monkey` says nothing; a bare number under a plural such as `max_tokens`
///   is a count and stays), an object or array value masked whole; what follows
///   a well-known key prefix (`sk-`, `AIza` …), also behind an encoded `=`
///   (`%3D`); the query values of an address written with escaped slashes
///   (`https:\/\/…`);
/// - masking happens before any cut, so a secret is never shown in part.
/// Known limit: a secret written into an address path (`/key/<value>/`) is shown.
///
/// Every pass is linear in its input: patterns start only where a word starts
/// (a lookbehind) and have no nested quantifiers, and JSON fields are read by a
/// scanner, not a pattern. `errorText` also reads only a fixed window.
enum SecretRedaction {
    /// Stands in for a hidden value.
    static let mask = "•••"

    /// A query parameter without a value this long is taken for a token.
    private static let longBareParameter = 12
    /// `errorText` reads at most this many characters, or four times its cap if that is more.
    static let minimumWindow = 4096
    /// What is dropped from the end of a window cut inside one long word: longer than any key's start.
    private static let unsafeCutMargin = 128

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    // MARK: Addresses

    /// `scheme://` (or `scheme:\/\/` inside JSON text), starting where a word starts.
    private static let schemePrefix = regex(#"(?<![A-Za-z0-9+.\-])[A-Za-z][A-Za-z0-9+.\-]{0,31}:(?://|\\/\\/)"#)

    /// An address as it may be shown. Text without `scheme://` comes back as it is.
    static func address(_ text: String) -> String {
        let ns = text as NSString
        guard let found = schemePrefix.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              found.range.location == 0, let schemeEnd = Range(found.range, in: text) else { return text }
        let scheme = String(text[schemeEnd])
        let rest = text[schemeEnd.upperBound...]
        // The authority ends where a client ends it.
        let authorityEnd = rest.firstIndex { "/\\?#".contains($0) } ?? rest.endIndex
        var authority = String(rest[..<authorityEnd])
        if let at = authority.lastIndex(of: "@") { authority = mask + "@" + authority[authority.index(after: at)...] }
        var tail = rest[authorityEnd...]
        var fragment = ""
        if let hash = tail.firstIndex(of: "#") {
            fragment = "#" + mask
            tail = tail[..<hash]
        }
        var shown = scheme + authority
        if let question = tail.firstIndex(of: "?") {
            shown += tail[..<question] + "?" + shownParameters(String(tail[tail.index(after: question)...]))
        } else {
            shown += tail
        }
        return shown + fragment
    }

    private static func shownParameters(_ query: String) -> String {
        var out = ""
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            if let equals = current.firstIndex(of: "=") {
                out += current[...equals] + mask
            } else {
                out += current.count >= longBareParameter ? mask : current
            }
            current = ""
        }
        for character in query {
            if character == "&" || character == ";" { flush(); out.append(character) } else { current.append(character) }
        }
        flush()
        return out
    }

    /// UTF-16 units that close an address written inside prose or JSON.
    private static func endsAddress(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x20, 0x09, 0x0A, 0x0D, 0x0B, 0x0C, 0x22, 0x27, 0x3C, 0x3E, 0x60, 0xA0, 0x2028, 0x2029: return true
        default: return false
        }
    }
    private static func isTrailingPunctuation(_ unit: UInt16) -> Bool {
        ".,;:!?)]}\\".utf16.contains(unit)
    }

    /// A text with every `scheme://` address in it shown as `address` shows it.
    static func inText(_ text: String) -> String {
        let ns = text as NSString
        let length = ns.length
        var result = ""
        var copied = 0
        for match in schemePrefix.matches(in: text, range: NSRange(location: 0, length: length)) {
            let start = match.range.location
            guard start >= copied else { continue } // inside the address before
            var end = match.range.location + match.range.length
            while end < length, !endsAddress(ns.character(at: end)) { end += 1 }
            while end > start + match.range.length, isTrailingPunctuation(ns.character(at: end - 1)) { end -= 1 }
            result += ns.substring(with: NSRange(location: copied, length: start - copied))
            result += address(ns.substring(with: NSRange(location: start, length: end - start)))
            copied = end
        }
        return result + ns.substring(from: copied)
    }

    // MARK: Credentials

    /// A name says secret when one of its segments (what `-`, `_`, `.`, `:` and
    /// a lower-to-upper case change divide it into) is one of these, singular or
    /// plural. Whole segments only, so `monkey` and `turnkey` say nothing; the
    /// run-together spellings services use are listed.
    private static let sensitiveSegments: Set<String> = [
        "key", "token", "secret", "password", "passwd", "passphrase", "auth", "authorization", "cookie", "session",
        "credential", "signature", "sig", "bearer",
        "apikey", "apitoken", "authtoken", "accesstoken", "refreshtoken", "idtoken", "sessiontoken", "clientsecret",
        "secretkey", "privatekey", "accesskey",
    ]

    private static func segments(_ name: String) -> [String] {
        var spaced = ""
        var previous: Character?
        for character in name {
            if character.isUppercase, let previous, previous.isLowercase || previous.isNumber { spaced.append("_") }
            spaced.append(character)
            previous = character
        }
        return spaced.lowercased().split { "-_.:".contains($0) }.map(String.init)
    }
    private static func saysSecret(_ segment: String) -> Bool {
        sensitiveSegments.contains(segment)
    }
    private static func singular(_ segment: String) -> String {
        segment.count > 3 && segment.hasSuffix("s") ? String(segment.dropLast()) : segment
    }
    /// Whether a field or header name says it holds a secret, and whether only its plural does.
    static func sensitivity(_ name: String) -> (sensitive: Bool, pluralOnly: Bool) {
        let parts = segments(name)
        let direct = parts.contains(where: saysSecret)
        let plural = parts.contains { saysSecret(singular($0)) }
        return (direct || plural, !direct)
    }

    /// The credential after `Bearer` or `Basic`, however short.
    private static let bearerValue = regex(#"\b(Bearer|bearer|BEARER|Basic|basic|BASIC)(\s+)[A-Za-z0-9._~+/=*\-]+"#)
    /// After `Token`, `ApiKey` or `Digest`, which are also ordinary words, only a value long enough to be one.
    private static let schemeValue = regex(#"\b(Token|ApiKey|Api-Key|Digest)(\s+)[A-Za-z0-9._~+/=*\-]{8,}"#)
    /// An authorization header line: everything after its name, whatever the scheme.
    private static let authorizationLine = regex(#"\b((?:Proxy-)?Authorization)(\s{0,8}:\s{0,8})[^\r\n"']+"#, [.caseInsensitive])
    private static let cookieLine = regex(#"\b((?:Set-)?Cookie)(\s*:\s*)[^\r\n"']+"#, [.caseInsensitive])
    private static let namedPair = regex(#"(?<![A-Za-z0-9_.\-])([A-Za-z][A-Za-z0-9_.\-]{0,63})(\s{0,8}[:=]\s{0,8})([^\s"'\\&,;}]+)"#)
    private static let knownTokenPrefixes = [
        "sk-", "sk_", "pk_", "rk_", "rk-", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_", "glpat-", "xoxa-", "xoxb-",
        "xoxp-", "xoxr-", "xoxs-", "AIza", "ya29.", "eyJ", "AKIA", "ASIA", "hf_", "gsk_", "xai-", "r8_", "whsec_", "pplx-",
        "nvapi-", "npm_", "pypi-", "dop_v1_", "SG.", "shpat_", "tvly-", "sess-", "csk-", "fw_",
    ]
    private static let knownToken = regex("(?:(?<![A-Za-z0-9])|(?<=%3[Dd]))(" + knownTokenPrefixes.map(NSRegularExpression.escapedPattern).joined(separator: "|")
                                          + ")[A-Za-z0-9_\\-.*…+/=]{8,}")

    private static func replace(_ pattern: NSRegularExpression, in text: String,
                                with transform: (_ groups: [String]) -> String) -> String {
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let groups = (0..<match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
            result += transform(groups)
            last = match.range.location + match.range.length
        }
        return result + ns.substring(from: last)
    }

    private static func isBareNumber(_ value: String) -> Bool {
        !value.isEmpty && Double(value) != nil
    }

    // MARK: JSON fields, by a linear scanner

    private static let quote: UInt16 = 0x22, apostrophe: UInt16 = 0x27, backslash: UInt16 = 0x5C
    private static let colon: UInt16 = 0x3A

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D }

    /// Where a string that opens at `start` ends (one past its closing quote), or
    /// the end of the text when it is never closed. `escaped` reads `\"…\"`, the
    /// form a JSON text takes inside another JSON string.
    private static func stringEnd(_ u: [UInt16], _ start: Int, quoteUnit: UInt16, escaped: Bool) -> Int {
        var j = start + (escaped ? 2 : 1)
        while j < u.count {
            if escaped {
                if u[j] == backslash, j + 1 < u.count, u[j + 1] == quoteUnit { return j + 2 }
                if u[j] == backslash { j += 2; continue }
            } else {
                if u[j] == backslash { j += 2; continue }
                if u[j] == quoteUnit { return j + 1 }
            }
            j += 1
        }
        return u.count
    }

    private static func opensString(_ u: [UInt16], _ i: Int, quoteUnit: UInt16, escaped: Bool) -> Bool {
        escaped ? (u[i] == backslash && i + 1 < u.count && u[i + 1] == quoteUnit) : u[i] == quoteUnit
    }

    /// One past the end of the container (`{…}` or `[…]`) opening at `start`,
    /// strings inside it skipped; the end of the text when it is never closed.
    private static func containerEnd(_ u: [UInt16], _ start: Int, quoteUnit: UInt16, escaped: Bool) -> Int {
        var depth = 0
        var j = start
        while j < u.count {
            let c = u[j]
            if opensString(u, j, quoteUnit: quoteUnit, escaped: escaped) {
                j = stringEnd(u, j, quoteUnit: quoteUnit, escaped: escaped)
                continue
            }
            if c == 0x7B || c == 0x5B { depth += 1 }
            if c == 0x7D || c == 0x5D {
                depth -= 1
                if depth == 0 { return j + 1 }
            }
            j += 1
        }
        return u.count
    }

    /// `"name": value` fields whose name says secret, with the value masked
    /// whole (a string, a number, an object or an array).
    private static func maskedFields(_ text: String, quoteUnit: UInt16, escaped: Bool) -> String {
        let u = Array(text.utf16)
        var out: [UInt16] = []
        out.reserveCapacity(u.count)
        let maskUnits = Array(mask.utf16)
        let width = escaped ? 2 : 1
        var i = 0
        while i < u.count {
            guard opensString(u, i, quoteUnit: quoteUnit, escaped: escaped) else { out.append(u[i]); i += 1; continue }
            let end = stringEnd(u, i, quoteUnit: quoteUnit, escaped: escaped)
            var j = end
            while j < u.count, isSpace(u[j]) { j += 1 }
            guard end <= u.count, end - i >= 2 * width, j < u.count, u[j] == colon else {
                // Not a field name. Resume at its closing quote, which may open
                // the next name (`"x". Body: {"password": …}`), so each quote is
                // looked at no more than twice. An unclosed string runs to the end.
                let closed = end - i >= 2 * width && end - width > i && opensString(u, end - width, quoteUnit: quoteUnit, escaped: escaped)
                let resume = closed ? end - width : end
                out.append(contentsOf: u[i..<resume]); i = resume; continue
            }
            let name = String(decoding: u[(i + width)..<(end - width)], as: UTF16.self)
            let sensitivity = sensitivity(name)
            var k = j + 1
            while k < u.count, isSpace(u[k]) { k += 1 }
            guard sensitivity.sensitive, k < u.count else { out.append(contentsOf: u[i..<end]); i = end; continue }
            out.append(contentsOf: u[i..<k])
            if opensString(u, k, quoteUnit: quoteUnit, escaped: escaped) {
                let valueEnd = stringEnd(u, k, quoteUnit: quoteUnit, escaped: escaped)
                let q = Array(u[k..<(k + width)])
                out.append(contentsOf: q); out.append(contentsOf: maskUnits); out.append(contentsOf: q)
                i = valueEnd
            } else if u[k] == 0x7B || u[k] == 0x5B {
                out.append(contentsOf: maskUnits)
                i = containerEnd(u, k, quoteUnit: quoteUnit, escaped: escaped)
            } else {
                var valueEnd = k
                while valueEnd < u.count, !isSpace(u[valueEnd]), !",}]\"'\\".utf16.contains(u[valueEnd]) { valueEnd += 1 }
                let value = String(decoding: u[k..<valueEnd], as: UTF16.self)
                if ["null", "true", "false"].contains(value) || (sensitivity.pluralOnly && isBareNumber(value)) {
                    out.append(contentsOf: u[k..<valueEnd])
                } else {
                    out.append(contentsOf: maskUnits)
                }
                i = valueEnd
            }
        }
        return String(decoding: out, as: UTF16.self)
    }

    // MARK: Error text

    /// The first `limit` characters of `text`, cut where no token, key or pair
    /// value is split; when the window is one long word, its last characters
    /// are dropped after masking (`dropTail`) so a cut key is never shown in part.
    private static func window(_ text: String, limit: Int) -> (text: String, dropTail: Bool) {
        guard text.utf16.count > limit else { return (text, false) }
        let head = String(text.prefix(limit))
        if let cut = head.lastIndex(where: { $0.isWhitespace || ",;&{}[]".contains($0) }) {
            return (String(head[...cut]), false)
        }
        return (head, true)
    }

    /// What a log line or an error message may hold of a failed request's
    /// answer (or any error text): at most `cap` characters, credentials and
    /// address parts masked first. Only a window of `max(4 × cap, 4096)`
    /// characters is read.
    static func errorText(_ text: String, cap: Int) -> String {
        let (input, dropTail) = window(text, limit: max(cap * 4, minimumWindow))
        var shown = replace(authorizationLine, in: input) { $0[1] + $0[2] + mask }
        shown = replace(bearerValue, in: shown) { $0[1] + $0[2] + mask }
        shown = replace(schemeValue, in: shown) { $0[1] + $0[2] + mask }
        shown = replace(cookieLine, in: shown) { $0[1] + $0[2] + mask }
        shown = maskedFields(shown, quoteUnit: quote, escaped: false)
        shown = maskedFields(shown, quoteUnit: apostrophe, escaped: false)
        shown = maskedFields(shown, quoteUnit: quote, escaped: true)
        shown = replace(namedPair, in: shown) { groups in
            let (name, separator, value) = (groups[1], groups[2], groups[3])
            let sensitivity = sensitivity(name)
            guard sensitivity.sensitive, value != mask, !value.hasPrefix(mask) else { return groups[0] }
            if sensitivity.pluralOnly, isBareNumber(value) { return groups[0] }
            // A scheme word keeps its place; the credential after it was masked above.
            if ["bearer", "basic", "token", "digest"].contains(value.lowercased()) { return groups[0] }
            return name + separator + mask
        }
        shown = replace(knownToken, in: shown) { $0[1] + mask }
        shown = inText(shown)
        if dropTail { shown = String(shown.dropLast(unsafeCutMargin)) }
        return String(shown.prefix(cap))
    }

    // MARK: Logs

    /// What a log line may say about a failed request: its kind, its status
    /// when the text names one, and the length of its text. Never the text.
    static func logSummary(_ error: Error) -> String {
        let text = error.localizedDescription
        var parts = ["kind=" + kind(of: error)]
        if let status = status(in: String(text.prefix(minimumWindow))) { parts.append("status=\(status)") }
        parts.append("length=\(text.count)")
        return parts.joined(separator: " ")
    }

    private static func kind(of error: Error) -> String {
        if let error = error as? LLMError {
            switch error {
            case .invalidAPIKey: return "invalidAPIKey"
            case .networkError(let underlying): return "networkError(\((underlying as NSError).domain) \((underlying as NSError).code))"
            case .providerError: return "providerError"
            case .transientError: return "transientError"
            case .decodingError: return "decodingError"
            case .rateLimited: return "rateLimited"
            case .cancelled: return "cancelled"
            case .unknown: return "unknown"
            }
        }
        let ns = error as NSError
        return "\(String(describing: type(of: error)))(\(ns.domain) \(ns.code))"
    }

    private static let statusPattern = regex(#"(?:HTTP|status code|API error|\[)\s{0,4}([1-5][0-9]{2})\b"#)

    /// The first HTTP status a provider error text names (`HTTP 401`, `[400]`, `API error 503`).
    static func status(in text: String) -> Int? {
        guard let match = statusPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }
}
