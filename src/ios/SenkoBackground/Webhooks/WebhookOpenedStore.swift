import Foundation

/// Which event opened which chat, kept per device so a second tap goes back to the chat instead of running again.
@MainActor
final class WebhookOpenedStore {
    static let shared = WebhookOpenedStore(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SenkoWebhookEvents.json"))
    private static let limit = 500

    private struct Entry: Codable {
        let eventId: String
        let sessionId: String
    }

    /// Oldest first.
    private var entries: [Entry]
    private let url: URL

    init(url: URL) {
        self.url = url
        entries = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func sessionId(for eventId: String) -> String? { entries.last { $0.eventId == eventId }?.sessionId }

    func record(eventId: String, sessionId: String) {
        entries.removeAll { $0.eventId == eventId }
        entries.append(Entry(eventId: eventId, sessionId: sessionId))
        entries = Array(entries.suffix(Self.limit))
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
