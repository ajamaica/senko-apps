import Foundation

/// A public GitHub skill location. Keep decoded components separate until the
/// final URL is built so branch names cannot introduce query parameters.
struct SkillGitHubSource: Equatable {
    let user: String
    let repo: String
    let branch: String
    let directory: [String]
    let documentURL: URL

    init?(_ input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URLComponents(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(),
              host == "github.com" || host == "raw.githubusercontent.com" else { return nil }
        let encoded = url.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true)
        let parts = encoded.compactMap { String($0).removingPercentEncoding }
        guard parts.count == encoded.count else { return nil }
        let raw = host == "raw.githubusercontent.com"
        guard parts.count >= (raw ? 3 : 4),
              raw || ["blob", "tree"].contains(parts[2]) else { return nil }
        let ref = raw ? 2 : 3
        guard Self.isComponent(parts[0]), Self.isComponent(parts[1]),
              !parts[ref].isEmpty, !parts[ref].contains("\0"),
              parts[ref].split(separator: "/").allSatisfy({ Self.isComponent(String($0)) }) else { return nil }
        let tail = Array(parts.dropFirst(ref + 1))
        guard tail.allSatisfy(Self.isComponent) else { return nil }
        user = parts[0]; repo = parts[1]; branch = parts[ref]
        let hasDocument = tail.last?.uppercased() == "SKILL.MD"
        directory = hasDocument ? Array(tail.dropLast()) : tail
        var document = URLComponents()
        document.scheme = raw ? url.scheme : "https"
        document.host = "raw.githubusercontent.com"
        document.percentEncodedPath = Self.path([user, repo, branch] + (hasDocument ? tail : tail + ["SKILL.md"]))
        if raw { document.percentEncodedQuery = url.percentEncodedQuery; document.fragment = url.fragment }
        guard let resolved = document.url else { return nil }
        documentURL = resolved
    }

    func contentsURL(relativeDirectory: [String]) -> URL {
        var url = URLComponents()
        url.scheme = "https"; url.host = "api.github.com"
        url.percentEncodedPath = Self.path(["repos", user, repo, "contents"] + directory + relativeDirectory)
        url.queryItems = [URLQueryItem(name: "ref", value: branch)]
        return url.url!
    }

    static func isComponent(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".."
            && !value.contains("/") && !value.contains("\\") && !value.contains("\0")
    }

    private static func path(_ components: [String]) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return "/" + components.map { $0.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "/")
    }
}
