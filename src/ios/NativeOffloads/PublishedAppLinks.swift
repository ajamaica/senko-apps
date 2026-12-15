import Foundation

/// Which published app a chat's folder is, on this device: chat id + folder path → app id.
///
/// Kept beside the app's other data rather than in the folder, so a copied folder is a new app and
/// the agent cannot point a folder at someone else's app by writing a file. A record outlives its
/// chat and its folder: the app is still published, and `list` still shows it.
final class PublishedAppLinks: @unchecked Sendable {
    static let shared = PublishedAppLinks(file: defaultFile)

    private struct Link: Codable, Equatable {
        var chat: String
        var folder: String
        var app: String
        /// The app's public address when the deploy that made the record said it, so the preview
        /// can offer Copy link and Open without asking the backend.
        var url: String?
    }

    /// A first deploy that was sent and never answered: the app may exist under this name.
    private struct Pending: Codable, Equatable {
        var chat: String
        var folder: String
        var name: String
        /// The apps the owner already had when the attempt was made. None of them can be the app
        /// the attempt created, whatever it is called.
        var known: [String]?
    }

    private struct Stored: Codable {
        var version = 1
        var links: [Link] = []
        /// Missing in files written before pending deploys were noted.
        var pending: [Pending]?
    }

    private let file: URL?
    private let lock = NSLock()
    private var links: [Link]
    private var pending: [Pending]

    /// `file` nil keeps the records in memory only (tests).
    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            links = stored.links
            pending = stored.pending ?? []
        } else {
            links = []
            pending = []
        }
    }

    private static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PublishedApps", isDirectory: true)
            .appendingPathComponent("links.json")
    }

    func appID(chat: String, folder: String) -> String? {
        let folder = Self.normalized(folder)
        return lock.withLock { links.first { $0.chat == chat && $0.folder == folder }?.app }
    }

    func set(_ appID: String, chat: String, folder: String, url: String? = nil) {
        let folder = Self.normalized(folder)
        change {
            let known = links.first { $0.chat == chat && $0.folder == folder && $0.app == appID }?.url
            links.removeAll { $0.chat == chat && $0.folder == folder }
            links.append(Link(chat: chat, folder: folder, app: appID, url: url ?? known))
        }
    }

    /// The public address of the app a folder is, when this device has seen it.
    func url(chat: String, folder: String) -> String? {
        let folder = Self.normalized(folder)
        return lock.withLock { links.first { $0.chat == chat && $0.folder == folder }?.url }
    }

    /// The folder `chat` published the app from, if it did.
    func folder(for appID: String, chat: String) -> String? {
        lock.withLock { links.first { $0.app == appID && $0.chat == chat }?.folder }
    }

    /// The app is gone: no folder in any chat is that app any more.
    func forget(appID: String) {
        change { links.removeAll { $0.app == appID } }
    }

    func forget(chat: String, folder: String) {
        let folder = Self.normalized(folder)
        change { links.removeAll { $0.chat == chat && $0.folder == folder } }
    }

    /// Every folder → app record of one chat.
    func all(chat: String) -> [String: String] {
        lock.withLock {
            Dictionary(links.filter { $0.chat == chat }.map { ($0.folder, $0.app) }, uniquingKeysWith: { _, new in new })
        }
    }

    /// Whether any folder in any chat on this device is that app.
    func isLinked(appID: String) -> Bool {
        lock.withLock { links.contains { $0.app == appID } }
    }

    // MARK: First deploys nobody heard back from

    func pendingName(chat: String, folder: String) -> String? {
        let folder = Self.normalized(folder)
        return lock.withLock { pending.first { $0.chat == chat && $0.folder == folder }?.name }
    }

    /// The ids noted with a pending first deploy: apps that existed before it.
    func pendingKnown(chat: String, folder: String) -> [String] {
        let folder = Self.normalized(folder)
        return lock.withLock { pending.first { $0.chat == chat && $0.folder == folder }?.known ?? [] }
    }

    func setPending(_ name: String, known: [String] = [], chat: String, folder: String) {
        let folder = Self.normalized(folder)
        change {
            pending.removeAll { $0.chat == chat && $0.folder == folder }
            pending.append(Pending(chat: chat, folder: folder, name: name, known: known))
        }
    }

    func clearPending(chat: String, folder: String) {
        let folder = Self.normalized(folder)
        change { pending.removeAll { $0.chat == chat && $0.folder == folder } }
    }

    /// Every folder → pending name of one chat.
    func allPending(chat: String) -> [String: String] {
        lock.withLock {
            Dictionary(pending.filter { $0.chat == chat }.map { ($0.folder, $0.name) }, uniquingKeysWith: { _, new in new })
        }
    }

    /// `/a/./b/../c/` and `/a/c` are one folder.
    static func normalized(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Runs `body` under the lock and saves when it changed anything.
    private func change(_ body: () -> Void) {
        lock.withLock {
            let before = (links, pending)
            body()
            guard links != before.0 || pending != before.1, let file else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(Stored(links: links, pending: pending)).write(to: file, options: .atomic)
            } catch {
                // The record stays in memory for this run. Losing it only means the next deploy asks again.
                Self.log.warning("Published app links could not be saved: \(error.localizedDescription)")
            }
        }
    }

    private static let log = AppLogger(category: "Publish")
}
