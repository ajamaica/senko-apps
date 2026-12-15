import Combine
import Foundation

/// Every native browser download in the process, per chat session, for the
/// downloads UI and for the agent (browser-automation spec §6.4).
@MainActor
final class BrowserDownloadCenter: ObservableObject {
    static let shared = BrowserDownloadCenter()

    struct Entry: Identifiable {
        enum State: Equatable {
            case downloading
            case completed(sizeText: String)
            case failed(reason: String)
        }

        let id: UUID
        let sessionId: String
        let filename: String
        let progress: Progress
        var state: State
        let startedAt: Date
        var seen: Bool
        let onCancel: (() -> Void)?

        var isDownloading: Bool { state == .downloading }
    }

    @Published private(set) var entries: [Entry] = []

    /// Per session, one pending agent-facing event per filename, oldest first.
    private var events: [String: [(filename: String, line: String)]] = [:]

    /// Destinations handed to downloads that have not finished, failed or
    /// been cancelled yet (standardized paths). Every tab of a session writes
    /// into the same workspace, so names are reserved here, not per tab.
    private var reservedPaths: Set<String> = []

    init() {}

    // MARK: - Destinations

    /// A free destination for `suggested` in `folder`: not on disk and not
    /// reserved by another download still in flight. Reserved until
    /// `releaseDestination(_:)`.
    func reserveDestination(in folder: URL, suggested: String) -> URL {
        let dir = folder.standardizedFileURL.path
        let taken = Set(reservedPaths.compactMap { path -> String? in
            let url = URL(fileURLWithPath: path)
            return url.deletingLastPathComponent().standardizedFileURL.path == dir ? url.lastPathComponent : nil
        })
        let destination = BrowserUseManager.uniqueDestination(in: folder, suggested: suggested, taken: taken)
        reservedPaths.insert(destination.standardizedFileURL.path)
        SenkoWebResource.setInFlight(destination, true)
        return destination
    }

    func releaseDestination(_ url: URL) {
        reservedPaths.remove(url.standardizedFileURL.path)
        SenkoWebResource.setInFlight(url, false)
    }

    func isReserved(_ url: URL) -> Bool {
        reservedPaths.contains(url.standardizedFileURL.path)
    }

    // MARK: - Queries

    func downloads(for sessionId: String) -> [Entry] {
        entries.filter { $0.sessionId == sessionId }
    }

    /// Entries still downloading plus finished entries nobody has looked at.
    func badgeCount(for sessionId: String) -> Int {
        entries.filter { $0.sessionId == sessionId && ($0.isDownloading || !$0.seen) }.count
    }

    // MARK: - Lifecycle

    @discardableResult
    func began(sessionId: String, filename: String, progress: Progress, onCancel: (() -> Void)? = nil) -> UUID {
        let entry = Entry(id: UUID(), sessionId: sessionId, filename: filename, progress: progress, state: .downloading,
                          startedAt: Date(), seen: false, onCancel: onCancel)
        entries.append(entry)
        queue(sessionId, filename, "- \(filename): download started → saving to \(Self.senkoURL(filename))")
        return entry.id
    }

    func finished(id: UUID, sizeText: String) {
        guard let i = index(id) else { return }
        entries[i].state = .completed(sizeText: sizeText)
        entries[i].seen = false
        let name = entries[i].filename
        queue(entries[i].sessionId, name,
              "- \(name): download COMPLETED (\(sizeText)) → \(Self.senkoURL(name)) (shell path: \(Self.shellPath(name)))")
    }

    func failed(id: UUID, reason: String) {
        guard let i = index(id) else { return }
        entries[i].state = .failed(reason: reason)
        entries[i].seen = false
        let name = entries[i].filename
        queue(entries[i].sessionId, name, "- \(name): download FAILED — \(reason)")
    }

    /// Cancels a download still in flight (from the panel).
    func cancel(id: UUID) {
        guard let i = index(id), entries[i].isDownloading else { return }
        let cancel = entries[i].onCancel
        entries[i].state = .failed(reason: AppLocalized("Cancelled"))
        entries[i].seen = true
        let name = entries[i].filename
        queue(entries[i].sessionId, name,
              "- \(name): download CANCELLED by the user — the partial file was removed. Do not assume this file exists.")
        cancel?()
    }

    func dismiss(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    func markAllSeen(for sessionId: String) {
        for i in entries.indices where entries[i].sessionId == sessionId { entries[i].seen = true }
    }

    /// Removes every finished (completed or failed) entry of the session.
    func clearFinished(for sessionId: String) {
        entries.removeAll { $0.sessionId == sessionId && !$0.isDownloading }
    }

    // MARK: - Agent report

    /// What the agent should know about this session's downloads: every
    /// in-flight download, plus each queued event for a file that is not in
    /// flight. Queued events are consumed. Nil when there is nothing to say.
    func agentReport(for sessionId: String) -> String? {
        let inFlight = entries.filter { $0.sessionId == sessionId && $0.isDownloading }
        let busy = Set(inFlight.map(\.filename))
        var lines = inFlight.map(Self.progressLine)
        for event in events[sessionId] ?? [] where !busy.contains(event.filename) { lines.append(event.line) }
        events[sessionId] = nil
        guard !lines.isEmpty else { return nil }
        return """
        [browser_downloads] The browser is handling file download(s) NATIVELY (triggered by page navigation/click, saved into this session's workspace):
        \(lines.joined(separator: "\n"))
        Do NOT re-download these files with curl/wget in shell_execute. Completed files are already fully saved at the given path; for in-progress downloads, wait and check again (e.g. via a later browser_use call or shell `ls -l \(SenkoPaths.Guest.workspace)/`) instead of downloading in parallel.
        """
    }

    // MARK: - Helpers

    private func index(_ id: UUID) -> Int? { entries.firstIndex { $0.id == id } }

    /// A newer event for the same file replaces the older one.
    private func queue(_ sessionId: String, _ filename: String, _ line: String) {
        var list = events[sessionId] ?? []
        list.removeAll { $0.filename == filename }
        list.append((filename, line))
        events[sessionId] = list
    }

    static func progressLine(_ e: Entry) -> String {
        let total = e.progress.totalUnitCount, done = max(e.progress.completedUnitCount, 0)
        let percent: String
        let bytes: String
        if total > 0 {
            let p = min(max(Double(done) / Double(total), 0), 1)
            percent = "\(Int((p * 100).rounded(.down)))%"
            bytes = "\(fileSize(done)) / \(fileSize(total))"
        } else {
            percent = "…"
            bytes = "\(fileSize(done)) so far"
        }
        return "- \(e.filename): downloading \(percent) (\(bytes)) → saving to \(senkoURL(e.filename))"
    }

    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(bytes, 0), countStyle: .file)
    }

    static func senkoURL(_ filename: String) -> String {
        "senko://workspace/" + (filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filename)
    }

    static func shellPath(_ filename: String) -> String { "\(SenkoPaths.Guest.workspace)/\(filename)" }
}
