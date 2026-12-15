import Foundation
import WebKit

// `fetch`, `get_cookies` and `set_cookies` (browser-automation spec §4.15,
// §4.17, §4.18).

extension BrowserUseManager {

    // MARK: - fetch

    func fetch(_ raw: String?, in view: WKWebView) async -> BrowserActionResult {
        guard let target = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty else {
            return .error("fetch requires 'url'")
        }
        let value: Any?
        do {
            value = try await BrowserScript.callAsync(BrowserUseJS.fetch(url: target), in: view, deadline: Self.fetchDeadline)
        } catch BrowserScriptError.timedOut(let seconds) {
            return .error("fetch did not finish within \(BrowserClock.wholeSeconds(seconds)) seconds")
        } catch {
            return scriptFailure(error)
        }
        guard let d = BrowserResultFormatter.dictionary(from: value) else { return .error("fetch returned no result") }
        if let message = d["error"] as? String { return .error(message) }
        guard let b64 = d["base64"] as? String, let data = Data(base64Encoded: b64) else {
            return .error("fetch returned data that could not be decoded")
        }
        let finalURL = (d["url"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? target
        let contentType = d["contentType"] as? String ?? ""
        let name = Self.fetchFileName(contentDisposition: d["contentDisposition"] as? String ?? "", finalURL: finalURL,
                                      contentType: contentType, now: Int(Date().timeIntervalSince1970))
        let status = BrowserResultFormatter.number(d["status"]) ?? "?"
        let text = [
            "Fetched \(finalURL)",
            "  Status: \(status)",
            "  Content-Type: \(contentType.isEmpty ? "(none)" : contentType)",
            "  Size: \(BrowserFileName.shortSize(data.count))",
            "  Filename: \(name)",
        ].joined(separator: "\n")
        return BrowserActionResult(text: text, fetchedFileData: data, fetchedFileName: name)
    }

    /// File name for fetched bytes: Content-Disposition (`filename*=UTF-8''`,
    /// quoted, bare), else the URL's last path component, both as
    /// `<now>_<name>`; else `fetch_<now>.<ext>` from the MIME type. Always a
    /// plain file name (no separators or leading dots).
    static func fetchFileName(contentDisposition: String, finalURL: String, contentType: String, now: Int) -> String {
        if let name = dispositionFileName(contentDisposition) {
            let safe = BrowserFileName.sanitized(name, fallback: "")
            if !safe.isEmpty { return "\(now)_\(safe)" }
        }
        if let last = URL(string: finalURL)?.lastPathComponent, !last.isEmpty, last != "/" {
            let safe = BrowserFileName.sanitized(last.removingPercentEncoding ?? last, fallback: "")
            if !safe.isEmpty { return "\(now)_\(safe)" }
        }
        return "fetch_\(now).\(fileExtension(forMIME: contentType))"
    }

    static func dispositionFileName(_ header: String) -> String? {
        let patterns = [#"filename\*\s*=\s*UTF-8''([^;]+)"#, #"filename\s*=\s*"([^"]*)""#, #"filename\s*=\s*([^;]+)"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = re.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)),
                  let r = Range(m.range(at: 1), in: header) else { continue }
            let raw = String(header[r]).trimmingCharacters(in: .whitespaces)
            let decoded = raw.removingPercentEncoding ?? raw
            if !decoded.isEmpty { return decoded }
        }
        return nil
    }

    static func fileExtension(forMIME contentType: String) -> String {
        let mediaType = contentType.split(separator: ";").first.map(String.init) ?? ""
        switch mediaType.trimmingCharacters(in: .whitespaces).lowercased() {
        case "text/html": return "html"
        case "text/plain": return "txt"
        case "text/css": return "css"
        case "text/csv": return "csv"
        case "application/json": return "json"
        case "application/xml", "text/xml": return "xml"
        case "application/pdf": return "pdf"
        case "image/png": return "png"
        case "image/jpeg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        case "application/zip": return "zip"
        case "application/gzip", "application/x-gzip": return "gz"
        default: return "bin"
        }
    }

    // MARK: - get_cookies

    func getCookies(keywords: [String]?, fuzzy: Bool, in view: WKWebView) async -> BrowserActionResult {
        guard let pageURL = view.url, let rawHost = pageURL.host, !rawHost.isEmpty else {
            return .error("get_cookies requires a loaded page (navigate first)")
        }
        let host = rawHost.lowercased()
        let root = BrowserDomain.registrable(host)
        let all = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let wanted = (keywords ?? []).map { $0.lowercased() }
        let cookies = all.filter { c in
            var d = c.domain.lowercased()
            while d.hasPrefix(".") { d.removeFirst() }
            guard !d.isEmpty, d == host || d == root || host.hasSuffix("." + d) else { return false }
            guard !wanted.isEmpty else { return true }
            let name = c.name.lowercased()
            return fuzzy ? wanted.allSatisfy { name.contains($0) } : wanted.contains(name)
        }.sorted { ($0.name, $0.domain, $0.path) < ($1.name, $1.domain, $1.path) }

        let filter = keywords.map { " keywords=\"\($0.joined(separator: " "))\" (fuzzy=\(fuzzy))" }
        guard !cookies.isEmpty else {
            let text = filter.map { "No cookies found for \(rawHost) matching\($0)." } ?? "No cookies found for \(rawHost)."
            return BrowserActionResult(text: text, pageURL: pageURL.absoluteString)
        }

        let safeRoot = String(String.UnicodeScalarView(root.replacingOccurrences(of: ".", with: "_").unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" || $0 == "-" ? $0 : "_"
        }))
        let guest = "\(SenkoPaths.Guest.offloads)/env_cookies_\(safeRoot)_\(Int(Date().timeIntervalSince1970)).sh"
        let hostPath: String?
        if let runtime = RustNativeInvocation.current {
            hostPath = runtime.hostPath(guest, writing: true)
        } else if let sid = sessionIdProvider?(), !sid.isEmpty {
            hostPath = SenkoFsRouter.shared.hostURL(forGuest: guest, sid: sid)?.path
        } else {
            return .error("Cookie export requires a caller session")
        }
        guard let hostPath else { return .error("Cookie export could not resolve \(guest)") }

        let vars = cookies.map { (cookie: $0, env: Self.cookieEnvName($0.name)) }
        var file = "#!/bin/sh\n"
        for v in vars { file += "export \(v.env)=\(Self.shellQuote(v.cookie.value))\n" }
        let header = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        file += "export BROWSER_COOKIE_HEADER=\(Self.shellQuote(header))\n"
        do {
            let url = URL(fileURLWithPath: hostPath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url, options: .atomic)
            // Cookie values are credentials: owner read/write only.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: hostPath)
        } catch {
            return .error("Cookie export could not write \(guest): \(error.localizedDescription)")
        }

        var lines = ["Retrieved \(cookies.count) cookie(s) for current site \(rawHost)\(filter.map { " with filter\($0)" } ?? "").",
                     "", "Stored env file:", "  \(guest)", "", "To use them in shell commands:", "  . \(guest) && command",
                     "", "Available cookie variables:"]
        for v in vars {
            lines += ["- cookie: \(v.cookie.name)", "  env: \(v.env)", "  value_length: \(v.cookie.value.count)"]
        }
        lines += ["", "You may define your own alias variables when needed for compatibility, for example:",
                  "  . \(guest) && MY_VAR=\"$\(vars[0].env)\" && command", "",
                  "The raw cookie values are stored only in the env file and are not included in this tool response."]
        return BrowserActionResult(text: lines.joined(separator: "\n"), pageURL: pageURL.absoluteString)
    }

    /// `COOKIE_<NAME>`: uppercased, every character other than an ASCII
    /// letter, digit or `_` turned into `_`.
    static func cookieEnvName(_ name: String) -> String {
        let upper = name.uppercased().unicodeScalars.map { s -> Character in
            (s.isASCII && (CharacterSet.alphanumerics.contains(s) || s == "_")) ? Character(s) : "_"
        }
        return "COOKIE_" + String(upper)
    }

    /// Single-quoted shell word (`'` → `'\''`).
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - set_cookies

    func setCookies(_ entries: [[String: Any]]?, in view: WKWebView) async -> BrowserActionResult {
        guard let pageURL = view.url, let host = pageURL.host, !host.isEmpty else {
            return .error("set_cookies requires a loaded page (navigate first)")
        }
        guard let entries else {
            return .error("set_cookies requires 'cookies': a JSON array of cookie objects, e.g. "
                          + #"[{"name":"sid","value":"…","domain":".example.com"}]. A JSON-encoded string of the array is "#
                          + "also accepted; from the shell, use --cookies-file <path>.")
        }
        guard !entries.isEmpty else { return .error("set_cookies: the 'cookies' array is empty") }

        let store = WKWebsiteDataStore.default().httpCookieStore
        var setNames: [String] = [], domains: Set<String> = [], failures: [String] = []
        for entry in entries {
            switch Self.makeCookie(entry, defaultDomain: host) {
            case .success(let cookie):
                await store.setCookie(cookie)
                setNames.append(cookie.name)
                domains.insert(cookie.domain)
            case .failure(let label):
                failures.append(label.text)
            }
        }
        guard !setNames.isEmpty else {
            return .error("set_cookies: no cookies were set (every entry was invalid: \(failures.joined(separator: ", ")))")
        }
        var text = "Set \(setNames.count) cookie(s) for \(domains.sorted().joined(separator: ", ")): "
            + setNames.joined(separator: ", ")
        if !failures.isEmpty {
            text += "\nSkipped \(failures.count) invalid entry(ies): \(failures.joined(separator: ", "))"
        }
        return BrowserActionResult(text: text, pageURL: pageURL.absoluteString)
    }

    struct CookieFailure: Error { let text: String }

    /// Builds a cookie from an exported entry (exact keys first, then
    /// case-insensitive; `httpOnly`/`http_only`, `expires`/`expirationDate`).
    /// `sameSite` is accepted and ignored.
    static func makeCookie(_ entry: [String: Any], defaultDomain: String) -> Result<HTTPCookie, CookieFailure> {
        func value(_ aliases: String...) -> Any? {
            for a in aliases { if let v = entry[a], !(v is NSNull) { return v } }
            for a in aliases {
                if let k = entry.keys.first(where: { $0.caseInsensitiveCompare(a) == .orderedSame }),
                   let v = entry[k], !(v is NSNull) { return v }
            }
            return nil
        }
        func string(_ v: Any?) -> String? {
            switch v {
            case let s as String: return s
            case let n as NSNumber:
                if BrowserInputField.isBoolean(n) { return n.boolValue ? "true" : "false" }
                return BrowserResultFormatter.number(n)
            default: return nil
            }
        }
        func flag(_ v: Any?) -> Bool {
            switch v {
            case let n as NSNumber: return BrowserInputField.isBoolean(n) ? n.boolValue : n.doubleValue != 0
            case let s as String: return ["true", "1", "yes"].contains(s.trimmingCharacters(in: .whitespaces).lowercased())
            default: return false
            }
        }
        guard let name = string(value("name")), !name.isEmpty, let cookieValue = string(value("value")) else {
            return .failure(CookieFailure(text: "(missing name/value)"))
        }
        var domain = string(value("domain"))?.trimmingCharacters(in: .whitespaces) ?? ""
        if domain.isEmpty { domain = defaultDomain }
        var path = string(value("path"))?.trimmingCharacters(in: .whitespaces) ?? ""
        if path.isEmpty { path = "/" }
        var props: [HTTPCookiePropertyKey: Any] = [.name: name, .value: cookieValue, .domain: domain, .path: path]
        if flag(value("secure")) { props[.secure] = "TRUE" }
        if flag(value("http_only", "httpOnly")) { props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        let rawExpiry = value("expires", "expirationDate")
        let seconds: Double? = {
            switch rawExpiry {
            case let n as NSNumber where !BrowserInputField.isBoolean(n): return n.doubleValue
            case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
            default: return nil
            }
        }()
        if let seconds, seconds.isFinite, seconds > 0 {
            // Year 9999 at most, so absurd values cannot overflow date math.
            props[.expires] = Date(timeIntervalSince1970: min(seconds, 253_402_300_799))
        }
        guard let cookie = HTTPCookie(properties: props) else { return .failure(CookieFailure(text: name)) }
        return .success(cookie)
    }
}
