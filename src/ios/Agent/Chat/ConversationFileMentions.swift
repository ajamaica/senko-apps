import Foundation
import Combine

/// Maintains one visible snapshot while the owned scanner produces fresh layers.
@MainActor
final class FileMentionIndex: ObservableObject {
    static let shared = FileMentionIndex()
    @Published private(set) var entries: [FileMentionEntry] = []
    @Published private(set) var isScanning = false

    private let worker = DispatchQueue(label: "com.usesenko.mentions.scan", qos: .userInitiated)
    private var requestedAt: Date?
    private var requestedSession: String?
    private var activeScan: FileMentionScanCancellation?
    private var accumulator = FileMentionScanSnapshot()
    var now: () -> Date = { Date() }

    private init() {}

    func matches(for query: String, limit: Int = 100) -> [FileMentionEntry] {
        FileMentionRanking.rank(entries, query: query, limit: limit, now: Date())
    }

    func refreshIfNeeded(sessionId: String?) {
        if !entries.isEmpty, requestedSession == sessionId,
           let requestedAt, now().timeIntervalSince(requestedAt) < 30 { return }
        forceRefresh(sessionId: sessionId, keepingEntries: true)
    }

    func invalidateCache(reason: String) {
        requestedAt = nil
        requestedSession = nil
    }

    func forceRefresh(sessionId: String?, keepingEntries: Bool = false) {
        let sameSession = requestedSession == sessionId
        activeScan?.cancel()
        let ticket = FileMentionScanCancellation()
        activeScan = ticket
        requestedAt = now()
        requestedSession = sessionId
        if !keepingEntries || !sameSession { entries = [] }
        accumulator = FileMentionScanSnapshot()
        isScanning = true

        var local: [FileMentionScanRoot] = []
        if let sessionId, !sessionId.isEmpty {
            local = [
                FileMentionScanRoot(scope: .workspace, hostURL: AIChatViewModel.senkoWorkspacePersistentDir(for: sessionId),
                                    linuxPrefix: AIChatViewModel.senkoWorkspaceLinuxDir, mountName: nil),
                FileMentionScanRoot(scope: .attachments, hostURL: AIChatViewModel.senkoAttachmentsPersistentDir(for: sessionId),
                                    linuxPrefix: AIChatViewModel.senkoAttachmentsLinuxDir, mountName: nil),
            ]
        }
        let common = [
            FileMentionScanRoot(scope: .shared, hostURL: AIChatViewModel.senkoSharedPersistentDir,
                                linuxPrefix: AIChatViewModel.senkoSharedLinuxDir, mountName: nil),
            FileMentionScanRoot(scope: .skills, hostURL: AIChatViewModel.senkoSkillsPersistentDir,
                                linuxPrefix: AIChatViewModel.senkoSkillsLinuxDir, mountName: nil),
            FileMentionScanRoot(scope: .memory, hostURL: AIChatViewModel.senkoMemoryPersistentDir,
                                linuxPrefix: AIChatViewModel.senkoMemoryLinuxDir, mountName: nil),
        ]
        let folders = MountedFoldersManager.shared
        let mounted = folders.entries.compactMap { entry -> FileMentionScanRoot? in
            guard let location = folders.resolvedURL(for: entry.id) else { return nil }
            return FileMentionScanRoot(scope: .mount, hostURL: location,
                                       linuxPrefix: AIChatViewModel.senkoMountsLinuxDir + "/" + entry.name,
                                       mountName: entry.name)
        }
        let sessionRoots = local
        worker.async { [weak self] in
            let scanner = FileMentionScanner(budget: 5_000, cancelled: { ticket.isCancelled })
            scanner.run(session: sessionRoots, shared: common, mounts: mounted) { batch, _, done in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activeScan === ticket, !ticket.isCancelled else { return }
                    self.entries = self.accumulator.merge(batch, previous: self.entries, done: done)
                    if done { self.isScanning = false }
                }
            }
        }
    }
}
