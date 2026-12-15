import SwiftUI

@MainActor final class RootSessionCommands: ObservableObject {
    let navigation: RootNavigationState
    let actions: RootActionState
    @Published var showDeleteConfirm = false
    @Published var isComputingDelete = false
    @Published var deleteInfo: SessionDeleteInfo?
    @Published var singleDeleteInfo: SessionDeleteInfo?
    @Published var sessionToDelete: ChatSession?
    @Published var pendingDeleteFolderId: String?
    @Published var sessionToEdit: ChatSession?
    @Published var regeneratingTitleSessionId: String?
    @Published var showExportPreview = false
    @Published var isExporting = false
    @Published var exportFileURL: URL?
    @Published var exportPreviewURL: URL?
    @Published var exportProgress: (done: Int, total: Int)?
    @Published var exportSummary: ExportSummary?
    private var measurement = UUID()
    private var confirmedDeletion = false
    private let log = AppLogger(category: "Session commands")

    init(navigation: RootNavigationState, actions: RootActionState) {
        self.navigation = navigation
        self.actions = actions
    }

    func isSessionHighlighted(_ sessionId: String) -> Bool {
        let visible = navigation.isWideLayout ? navigation.selectedSessionId
            : (navigation.currentStackSessionId ?? navigation.selectedSessionId)
        return visible == sessionId || (DraftSessionID.isDraft(visible) && navigation.newSessionRealId == sessionId)
    }

    private func releaseVisibleSession(ifDeleting id: String) {
        guard isSessionHighlighted(id) else { return }
        navigation.selectedSessionId = nil
        navigation.newSessionRealId = nil
        navigation.activeDraftId = nil
        if !navigation.isWideLayout {
            navigation.currentStackSessionId = nil
            navigation.commitNavigationPath(NavigationPath(), animated: false)
        }
    }

    private func detach(_ ids: Set<String>) {
        for id in ids {
            releaseVisibleSession(ifDeleting: id)
            ViewModelCache.shared.remove(sessionId: id)
            BrowserUseOffloadBridge.releasePool(forSession: id)
        }
        navigation.sessions.removeAll { ids.contains($0.id) }
    }

    /// Deletes one chat; files in `info` that aren't in `deleting` are kept.
    func deleteSession(_ session: ChatSession, info: SessionDeleteInfo?, deleting: Set<String>) {
        let kept = (info?.artifacts ?? []).filter { !deleting.contains($0.id) }
        detach([session.id])
        Task {
            await Self.delete(session.id, keeping: kept)
            // A pick-up suggestion may point at the deleted chat.
            await SuggestionScheduler.replan()
        }
    }

    /// Moves `kept` out of the chat's folder, then deletes the chat and what's left in its folder.
    /// The moved files' cloud copies are deleted too: they now live in shared, which isn't synced per chat.
    private static func delete(_ id: String, keeping kept: [ChatArtifact]) async {
        let folder = SessionDeleteInfo.sessionsRoot.appendingPathComponent(id, isDirectory: true)
        let keptPaths = Set(kept.map(\.relativePath))
        let movedRecords = kept.isEmpty ? [] : SessionFileScan.allPaths(under: folder).filter { path in
            keptPaths.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        let moves = await Task.detached(priority: .userInitiated) { ChatArtifactKeeper.keep(kept) }.value
        await ChatStore.shared.deleteSession(id)
        for path in movedRecords { await ChatStore.shared.markSessionFileForCloudDeletion(sessionId: id, relPath: path) }
        SessionDeleteInfo.removeFiles(of: id)
        SenkoArtifactStore.shared.chatDeleted(folder: folder, moves: moves)
    }

    func deleteSelectedSessions(deleting: Set<String>) {
        let ids = actions.selectedIds
        let artifacts = deleteInfo?.artifacts ?? []
        confirmedDeletion = true
        let folder = pendingDeleteFolderId
        pendingDeleteFolderId = nil
        measurement = UUID()
        deleteInfo = nil
        showDeleteConfirm = false
        detach(ids)
        Task {
            for id in ids {
                await Self.delete(id, keeping: artifacts.filter { $0.sessionId == id && !deleting.contains($0.id) })
            }
            if let folder { _ = await ChatStore.shared.dissolveFolder(folder) }
            navigation.refreshSessionList()
            // A pick-up suggestion may point at a deleted chat.
            await SuggestionScheduler.replan()
        }
    }

    func requestDelete(_ ids: Set<String>) {
        confirmedDeletion = false
        measurement = UUID()
        let token = measurement
        let total = navigation.sessions.count
        let titles = titles(of: ids)
        deleteInfo = nil
        isComputingDelete = true
        showDeleteConfirm = true
        Task {
            let info = await Task.detached(priority: .userInitiated) {
                SessionDeleteInfo.measure(ids, of: total, titles: titles)
            }.value
            guard measurement == token, showDeleteConfirm else { return }
            deleteInfo = info
            isComputingDelete = false
        }
    }

    func requestDeleteFolderWithSessions(_ folder: ChatFolder) {
        pendingDeleteFolderId = folder.id
        actions.selectedIds = Set(navigation.sessions.filter { $0.folderId == folder.id }.map(\.id))
        requestDelete(actions.selectedIds)
    }

    func finishDeletionSheet() {
        measurement = UUID()
        pendingDeleteFolderId = nil
        deleteInfo = nil
        isComputingDelete = false
        if confirmedDeletion {
            actions.selectedIds = []
            actions.isSelecting = false
        }
        confirmedDeletion = false
    }

    func requestSingleDelete(_ session: ChatSession) {
        sessionToDelete = session
        singleDeleteInfo = nil
        let total = navigation.sessions.count
        let titles = titles(of: [session.id])
        Task {
            let info = await Task.detached(priority: .userInitiated) {
                SessionDeleteInfo.measure([session.id], of: total, titles: titles)
            }.value
            if sessionToDelete?.id == session.id { singleDeleteInfo = info }
        }
    }

    private func titles(of ids: Set<String>) -> [String: String] {
        Dictionary(navigation.sessions.filter { ids.contains($0.id) }.map { ($0.id, $0.title ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    func regenerateTitle(sessionId: String) {
        guard regeneratingTitleSessionId == nil else { return }
        regeneratingTitleSessionId = sessionId
        Task {
            defer { regeneratingTitleSessionId = nil }
            do {
                try await AIChatViewModel.regenerateSessionTitle(sessionId: sessionId)
                navigation.refreshSessionList()
            } catch { log.warning("Title generation failed: \(error.localizedDescription)") }
        }
    }

    func saveTitle(session: ChatSession, title: String, category: String?) {
        Task {
            await ChatStore.shared.updateSessionTitle(session.id, title: title, category: category)
            navigation.refreshSessionList()
        }
    }

    func exportSessions(ids: Set<String>, format: SessionExport.Format) {
        guard !isExporting, !ids.isEmpty else { return }
        let sessions = navigation.sessions.filter { ids.contains($0.id) }
        guard !sessions.isEmpty else { return }
        isExporting = true
        showExportPreview = false
        exportProgress = (0, 0)
        exportFileURL = nil
        exportPreviewURL = nil
        exportSummary = nil
        Task {
            defer { isExporting = false; exportProgress = nil }
            do {
                let result = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let manager = FileManager.default
                    let job = manager.temporaryDirectory.appendingPathComponent("SenkoExports", isDirectory: true)
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    let payload = job.appendingPathComponent("payload", isDirectory: true)
                    try manager.createDirectory(at: payload, withIntermediateDirectories: true)
                    do {
                        let name = SessionExport.baseName(for: sessions, requested: ids.count)
                        let file = payload.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
                        let progress: SessionExport.Progress = { [weak self] done, total in
                            Task { @MainActor in self?.exportProgress = (done, total) }
                        }
                        var summary: ExportSummary
                        switch format {
                        case .json: summary = try await SessionExport.writeJSON(sessions, to: file, progress: progress)
                        case .plainText: summary = try await SessionExport.writePlainText(sessions, to: file, progress: progress)
                        }
                        let archive = job.appendingPathComponent(name).appendingPathExtension("zip")
                        let sharedFile: URL
                        do {
                            try await SessionExport.zip(payload, to: archive)
                            sharedFile = archive
                        } catch {
                            AppLogger(category: "Session export").warning("Archive unavailable; using the export file: \(error.localizedDescription)")
                            sharedFile = file
                        }
                        summary.format = format == .json ? "JSON" : "Plain Text"
                        summary.sessionCount = sessions.count
                        summary.fileSizeBytes = (try? manager.attributesOfItem(atPath: sharedFile.path)[.size] as? NSNumber)?.int64Value ?? 0
                        return (sharedFile, file, summary)
                    } catch {
                        try? manager.removeItem(at: job)
                        throw error
                    }
                }.value
                exportFileURL = result.0
                exportPreviewURL = result.1
                exportSummary = ids.count > 1 ? result.2 : nil
                try await Task.sleep(nanoseconds: 600_000_000)
                showExportPreview = true
            } catch { log.warning("Session export failed: \(error.localizedDescription)") }
        }
    }
}
