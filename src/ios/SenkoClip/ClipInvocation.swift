import Foundation

/// Only the fixed chat experience can be invoked; URLs cannot supply prompts or endpoints.
enum ClipArtifact: String, Identifiable {
    case chat
    var id: String { rawValue }

    static func parse(_ url: URL) -> Self? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "senko.computer", parts.port == nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath == "/clip/chat" else { return nil }
        return .chat
    }
}
