import Foundation

/// Route files live at Library/SenkoChat/senko/<sid>/maps/<id>.json and are
/// referenced as senko://maps/<id>.json (resolved by resolveSenkoFileURL).
enum MapRouteStore {
    private static let refPattern = try! NSRegularExpression(pattern: #"^senko://maps/r_[0-9a-f]{12}\.json\z"#)

    static func isValidRef(_ ref: String) -> Bool {
        refPattern.firstMatch(in: ref, range: NSRange(ref.startIndex..., in: ref)) != nil
    }

    static func newRouteID() -> String {
        "r_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
    }

    static func directory(for sid: String) -> URL {
        AIChatViewModel.senkoPersistentBase
            .appendingPathComponent(sid, isDirectory: true)
            .appendingPathComponent("maps", isDirectory: true)
    }

    static func write(_ route: RouteFile, sessionId sid: String) throws -> String {
        let dir = directory(for: sid)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(route)
        try data.write(to: dir.appendingPathComponent("\(route.id).json"), options: .atomic)
        return "senko://maps/\(route.id).json"
    }

    /// `sessionId` is the chat that shows the map; without one, the active chat.
    static func read(ref: String, sessionId: String? = nil) -> RouteFile? {
        guard isValidRef(ref), let url = URL(string: ref),
              let file = resolveSenkoFileURL(url: url, sessionID: sessionId ?? AIChatViewModel.activeSessionId),
              let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              (attrs[.size] as? Int ?? .max) <= 2_000_000,
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(RouteFile.self, from: data)
    }
}
