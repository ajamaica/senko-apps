import Foundation

/// Where a web search goes when its engine cannot be reached. Some networks
/// drop every packet to Google or DuckDuckGo (mainland China does), so the
/// same search is run on Bing, which those networks carry.
enum BrowserSearchFallback {
    static let fallbackHost = "www.bing.com"
    /// How long an engine that did not answer is skipped without trying it again.
    static let memory: TimeInterval = 600

    /// The Bing address for a Google or DuckDuckGo search or home page; nil for anything else.
    static func alternative(for url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), isSearchEngine(host),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var bing = URLComponents()
        bing.scheme = "https"
        bing.host = fallbackHost
        let path = parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path
        // The query is carried over still encoded, so `+` and `%2B` keep their meaning.
        let query = parts.percentEncodedQueryItems?.first { $0.name == "q" }?.value ?? ""
        switch (path, query.isEmpty) {
        case ("", true):
            bing.path = "/"
        case ("", false), ("/search", false), ("/html", false), ("/lite", false):
            bing.path = "/search"
            bing.percentEncodedQueryItems = [URLQueryItem(name: "q", value: query)]
        default:
            return nil
        }
        return bing.url
    }

    /// `google.com`, `www.google.co.jp`, `google.com.hk`, `duckduckgo.com`, `html.duckduckgo.com`.
    static func isSearchEngine(_ host: String) -> Bool {
        if host == "duckduckgo.com" || host.hasSuffix(".duckduckgo.com") { return true }
        var labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.first == "www" { labels.removeFirst() }
        guard labels.first == "google" else { return false }
        // google.<tld>, or a country form such as google.co.jp and google.com.hk.
        return labels.count == 2 || (labels.count == 3 && ["co", "com"].contains(labels[1]) && labels[2].count == 2)
    }

    // MARK: Engines that did not answer

    private static let lock = NSLock()
    private static var unreachable: [String: Date] = [:]

    /// Remembers that `host` did not answer, so the next search skips the wait.
    static func noteUnreachable(_ host: String, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        unreachable[host.lowercased()] = now.addingTimeInterval(memory)
    }

    static func isKnownUnreachable(_ host: String, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let until = unreachable[host.lowercased()] else { return false }
        if until > now { return true }
        unreachable[host.lowercased()] = nil
        return false
    }

    /// Whether the address bar's own engine was just found unreachable (its suggestions then come from the fallback).
    static var defaultEngineIsUnreachable: Bool { isKnownUnreachable("www.google.com") }

    static func forget() {
        lock.lock(); defer { lock.unlock() }
        unreachable = [:]
    }
}
