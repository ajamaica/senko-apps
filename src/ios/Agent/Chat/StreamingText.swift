import Foundation

/// Streamed text that arrived while the message list wasn't being updated:
/// only the newest text per block is kept, in the order blocks first
/// arrived, and a final flush stays final even when more text follows.
struct DeferredTextUpdates {
    struct Update {
        let messageId: UUID
        let blockId: UUID
        let text: String
        let parsedMarkdown: MarkdownContent?
        let cacheAttributedString: Bool
    }

    private var updates: [Update] = []

    var isEmpty: Bool { updates.isEmpty }

    mutating func hold(_ update: Update) {
        guard let index = updates.firstIndex(where: { $0.messageId == update.messageId && $0.blockId == update.blockId }) else {
            updates.append(update)
            return
        }
        updates[index] = Update(messageId: update.messageId, blockId: update.blockId, text: update.text,
                                parsedMarkdown: update.parsedMarkdown,
                                cacheAttributedString: update.cacheAttributedString || updates[index].cacheAttributedString)
    }

    mutating func takeAll() -> [Update] {
        defer { updates = [] }
        return updates
    }
}

/// The thinking level a chat uses, within what its model allows.
enum ThinkingLevelChoice {
    /// What picking `level` stores: Off as is, anything else no higher than
    /// the model's ceiling (XHigh when no model resolves).
    static func picked(_ level: ThinkingLevel, ceiling: ThinkingLevel?) -> ThinkingLevel {
        level == .off ? .off : min(level, ceiling ?? .xhigh)
    }

    /// What a stored level means for the model now: capped at its ceiling
    /// (a level saved under a higher one is never rewritten), then moved down
    /// to the nearest tier the model offers, or up to its lowest one, so the
    /// level shown is the level sent.
    static func effective(_ stored: ThinkingLevel, ceiling: ThinkingLevel?, offered: [ThinkingLevel]) -> ThinkingLevel {
        guard stored.isEnabled else { return stored }
        guard let ceiling else { return min(stored, .xhigh) }
        let capped = min(stored, ceiling)
        guard !offered.isEmpty, !offered.contains(capped) else { return capped }
        return offered.last { $0 <= capped } ?? offered[0]
    }
}

/// `![…](….mp3?auto_play=true)` in a reply plays that audio file at once.
enum AutoPlayLink {
    private static let pattern = try? NSRegularExpression(
        pattern: #"!\[[^\]]*\]\(([^)]+\.(?:mp3|m4a|wav|aac|ogg|flac)\?[^)]*auto_play=(?:true|1)[^)]*)\)"#,
        options: .caseInsensitive)

    /// The first such link, without its query.
    static func firstURL(in text: String) -> URL? {
        guard !text.isEmpty, let pattern,
              let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2, let range = Range(match.range(at: 1), in: text),
              let url = URL(string: String(text[range])),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = nil
        return components.url
    }

    /// A senko:// link's file: in the shared folders (memory, skills,
    /// shared) or in the session on screen, trying each way the path may
    /// have been encoded. Nil when no such file exists.
    static func file(for url: URL, globalFolders: [String: URL], sessionFolder: URL?,
                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL? {
        guard url.scheme == "senko", let host = url.host else { return nil }
        let paths = SenkoURLPathDecoding.subPathCandidates(for: url)
        var roots: [URL] = []
        if let global = globalFolders[host] { roots.append(global) }
        if let sessionFolder { roots.append(sessionFolder.appendingPathComponent(host, isDirectory: true)) }
        for root in roots {
            if let found = paths.lazy.map({ root.appendingPathComponent($0) }).first(where: exists) { return found }
        }
        return nil
    }
}

enum ImageMime {
    /// From the file's first bytes: PNG, GIF, WebP (any RIFF), otherwise JPEG.
    static func detect(_ data: Data) -> String {
        guard data.count >= 4 else { return "image/jpeg" }
        switch Array(data.prefix(4)) {
        case [0x89, 0x50, 0x4E, 0x47]: return "image/png"
        case [0x47, 0x49, 0x46, 0x38]: return "image/gif"
        case [0x52, 0x49, 0x46, 0x46]: return "image/webp"
        default: return "image/jpeg"
        }
    }
}
