import SwiftUI
import os

/// Saving, recovery copies and files changed on disk (`CodeWorkspaceModel`).
extension CodeWorkspaceModel {
    // MARK: Saving

    /// Autosave: every dirty text tab that isn't waiting for an answer (Reload / Keep mine, or Save for a file deleted
    /// on disk), each looked up again after every save (a save's rescan can close other tabs). Throws when a save
    /// failed, so autosave keeps it pending: ⌘S, the background flush and Try again save it again.
    func saveDirty() async throws {
        guard let session else { return }
        var failed = false
        for id in tabs.map(\.id) {
            guard let index = tabSet.index(of: id) else { continue }
            let tab = tabs[index]
            guard tab.dirty, tab.kind == .text, tab.buffer != 0, tab.notice != .diskChanged, tab.notice != .deletedOnDisk,
                  tab.notice != .recovered else { continue }
            if await !save(id, session: session, force: false) { failed = true }
        }
        if failed { throw CodeFailure.storage("save failed") }
    }

    /// Saves the tab's buffer off the main thread; false when the save failed (not a file changed on disk, which asks).
    /// A file deleted on disk is written again (with the folders it was in, through the engine), as a forced save. An
    /// edit that landed during the write stays unsaved.
    func save(_ id: CodeTab.ID, session: CodeSession, force: Bool) async -> Bool {
        guard let index = tabSet.index(of: id) else { return true }
        let tab = tabs[index]
        guard tab.buffer != 0 else { return true }
        if tab.notice == .deletedOnDisk { recreateFolders(of: tab.path, session: session) }
        let buffer = tab.buffer, forced = force || tab.notice == .deletedOnDisk
        var answer: Error?
        #if DEBUG
        answer = saveAnswerForTests
        #endif
        let result: Result<CodeSaveResult, Error> = if let answer { .failure(answer) }
            else { await Self.offMain { try session.save(buffer: buffer, force: forced) } }
        // The tab may have closed or reloaded meanwhile: its answer is then not this tab's.
        guard let index = tabSet.index(of: id), tabs[index].buffer == buffer else { return true }
        switch result {
        case .success(let saved):
            tabSet[index].dirty = tabs[index].revision == saved.revision ? saved.dirty : true
            switch tabs[index].notice {
            case .diskChanged, .deletedOnDisk, .saveFailed, .recovered, .linkInPath: tabSet[index].notice = nil
            default: break
            }
            removeRecovery(tabs[index].path)
            // Our own write shows in the next rescan: take it now, and act on anything else that changed there.
            await rescanFolder(of: tabs[index].path, session: session)
            return true
        case .failure(CodeFailure.diskChanged):
            tabSet[index].notice = .diskChanged
            return true
        case .failure(CodeFailure.linkInPath):
            // Nothing was written; the text stays in the buffer, unsaved, and the banner says why.
            tabSet[index].notice = .linkInPath
            return false
        case .failure(let error):
            log.error("save failed: \(String(describing: type(of: error)), privacy: .public)")
            tabSet[index].notice = .saveFailed
            return false
        }
    }

    /// The folders down to `path`, made through the engine where they are missing (one that exists is refused, which is
    /// fine).
    func recreateFolders(of path: String, session: CodeSession) {
        var folder = ""
        for part in (path as NSString).deletingLastPathComponent.split(separator: "/") {
            folder = folder.isEmpty ? String(part) : folder + "/" + part
            try? session.create(folder, dir: true)
        }
        tree.refresh([""] + Array(tree.expanded))
    }

    /// Keep mine: writes the buffer over the file that changed on disk. Save on a file deleted on disk: writes it again.
    /// Recovered edits: puts them in the buffer, to be saved.
    func keepMine() async {
        guard let session, let index = activeIndex else { return }
        if tabs[index].notice == .recovered { return await keepRecovered(tabs[index].id) }
        _ = await save(tabs[index].id, session: session, force: true)
    }

    /// Try again on a failed save.
    func retrySave() async {
        try? await saveNow()
    }

    /// Reload: drops the buffer's edits and reads the file again, keeping the caret's line. Recovered edits: Discard
    /// (a file made again only to show them goes back to the project's trash).
    func reload() async {
        guard let index = activeIndex else { return }
        if tabs[index].notice == .recovered {
            let path = tabs[index].path
            removeRecovery(path)
            tabSet[index].notice = nil
            view?.readOnly = tabs[index].kind != .text
            if recreatedForRecovery.remove(path) != nil { deleteEntry(path) }
            // Kept edits of a deleted file: Discard drops them with their tab (there is no file to reload).
            if keptForDeletedFile.remove(path) != nil {
                let before = tabSet
                tabSet.close(tabs[index].id)
                closeBuffers(droppedSince: before)
                if let next = activeTab { activate(next) }
            }
            return
        }
        await reopen(tabs[index].id)
    }

    /// What `saver` writes (app data, never the project folder).
    func snapshot() -> CodeProjectState {
        CodeStateSaver.snapshot(tabs: tabs, active: activeIndex, phoneTab: phoneTab, senkoOpen: senkoOpen, panes: panes,
                                expanded: tree.expanded, recentFiles: recentFiles)
    }

    /// The restore notice was read.
    func dismissRestoreNotice() { droppedAtRestore = [] }

    // MARK: Recovery copies

    /// Writes a recovery copy (SE_SAVE_COPY, off the main thread) of each tab's unsaved text in the project's app data,
    /// never inside the project. Paths and text never reach the log.
    func writeRecoveries(_ list: [CodeTab]) async {
        guard let session, !list.isEmpty else { return }
        // A recovered tab's copy is the rescued text: it is never written over before its banner is answered.
        for tab in list where tab.notice != .recovered {
            guard let url = try? await coordinator.recoveryURL(for: tab.path, in: project.id) else { continue }
            let buffer = tab.buffer
            // A failed copy keeps the copy written before it, if any.
            if case .failure(let error) = await Self.offMain({ try session.saveCopy(buffer: buffer, to: url) }) {
                log.error("recovery copy failed: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
    }

    /// A tab's edits were saved, reloaded or discarded: its recovery copy goes.
    func removeRecovery(_ path: String) {
        coordinator.removeRecovery(for: path, in: project.id)
    }

    /// Recovery copies left by a close that couldn't save (the app went away first): each file whose text on disk differs
    /// opens in a tab with the `.recovered` notice (Keep mine / Discard); the first becomes active. A file deleted on disk
    /// is made again, empty, so its tab can offer the edits (Discard moves it back to the trash). A copy whose edits the
    /// engine still holds (the buffer opened unsaved), or whose text equals the file's, goes. A copy whose file can't be
    /// opened (unreadable, the tab limit) stays for the next open, and the open's failure shows.
    func offerRecoveries() async {
        guard let session else { return }
        var first: CodeTab.ID?
        let active = activeTab
        for (path, url) in await coordinator.recoveries(in: project.id).sorted(by: { $0.key < $1.key }) {
            // Opened first: the engine may still hold the edits (a close kept them), even for a file now gone.
            await open(path)
            if !tabs.contains(where: { $0.path == path && $0.buffer != 0 }) {
                let folder = (path as NSString).deletingLastPathComponent
                let listed = await Self.offMain { try session.listDir(folder) }
                let missing: Bool
                switch listed {
                case .success(let entries): missing = !entries.contains { $0.path == path }
                case .failure: missing = true
                }
                guard missing else { continue }
                error = nil
                recreateFolders(of: path, session: session)
                if (try? session.create(path, dir: false)) != nil { recreatedForRecovery.insert(path) }
                await open(path)
            }
            guard let index = tabs.firstIndex(where: { $0.path == path }), let cache = caches[tabs[index].id] else { continue }
            // Edits the engine kept for a file deleted on disk: offered as recovered, the copy kept, the file not made
            // again until Keep mine.
            if tabs[index].dirty, tabs[index].notice == .deletedOnDisk {
                tabSet[index].notice = .recovered
                tabSet[index].preview = false
                keptForDeletedFile.insert(path)
                if first == nil { first = tabs[index].id }
                continue
            }
            let copy = (try? String(contentsOf: url, encoding: .utf8))?.replacingOccurrences(of: "\r\n", with: "\n")
            let current = (0..<cache.lineCount).map { cache.wholeText($0) }.joined(separator: "\n")
            if tabs[index].dirty || copy == nil || copy == current {
                coordinator.removeRecovery(for: path, in: project.id)
                recreatedForRecovery.remove(path)
                continue
            }
            tabSet[index].notice = .recovered
            tabSet[index].preview = false
            if first == nil { first = tabs[index].id }
        }
        if let target = first ?? active { activate(target) }
    }

    /// Keep mine on recovered edits: the copy's text replaces the buffer's (one undo step), unsaved, so autosave
    /// writes it.
    func keepRecovered(_ id: CodeTab.ID) async {
        guard !closed, let session, let index = tabSet.index(of: id), let cache = caches[id] else { return }
        let path = tabs[index].path
        guard let url = await coordinator.recoveries(in: project.id)[path],
              let text = try? String(contentsOf: url, encoding: .utf8), let index = tabSet.index(of: id) else {
            if let index = tabSet.index(of: id) { tabSet[index].notice = nil }
            return
        }
        let tab = tabs[index]
        // The engine kept these edits and the file is gone: writing it again is Keep mine.
        if keptForDeletedFile.remove(path) != nil {
            tabSet[index].notice = .deletedOnDisk
            view?.readOnly = tabs[index].kind != .text
            _ = await save(id, session: session, force: true)
            return
        }
        let last = max(1, cache.lineCount) - 1
        let end = CodePos(line: last, col: UInt32(cache.wholeText(last).utf16.count))
        let all = [CodeSel(anchor: CodePos(line: 0, col: 0), head: end)]
        do {
            let result = try session.command(CodeCommandRequest(buffer: tab.buffer, revision: tab.revision, selections: all,
                                                                command: .insert(text)))
            let info = try session.info(buffer: tab.buffer)
            tabSet[index].revision = result.revision
            tabSet[index].selections = result.selections
            tabSet[index].dirty = true
            tabSet[index].notice = nil
            recreatedForRecovery.remove(tab.path)
            view?.readOnly = tabs[index].kind != .text
            cache.reset(lineCount: info.lineCount)
            if let view, view.cache === cache { view.documentChanged(); view.engineChanged(selections: result.selections, changed: nil) }
            autosave.touched()
        } catch {
            self.error = CodeFailure.message(for: error)
        }
    }

    // MARK: Files on disk

    /// Acts on what a rescan found: changed files' tabs reload or ask, deleted files' tabs close or keep their edits
    /// (`CodeTabs.deleted`), and the tree lists the changed folders again.
    func absorb(_ changes: [CodeChange], saved: String? = nil) async {
        guard !changes.isEmpty else { return }
        var reload: [(CodeTab.ID, UInt64)] = []
        let before = tabSet
        for change in changes where change.path != saved {
            if change.kind == .deleted {
                tabSet.deleted(change.path)
                continue
            }
            // A restored tab not read yet reads the file as it is now.
            guard let index = tabs.firstIndex(where: { $0.path == change.path }), tabs[index].kind != .binary,
                  tabs[index].buffer != 0 else { continue }
            if tabs[index].dirty {
                tabSet[index].notice = .diskChanged
            } else {
                reload.append((tabs[index].id, tabs[index].revision))
            }
        }
        if tabSet.open.map(\.id) != before.open.map(\.id) { closeBuffers(droppedSince: before) }
        tree.refresh(changes.map { tree.parent(of: $0.path) })
        // Each reload waits for the ones before it: a tab typed in meanwhile keeps its edits and asks instead.
        for (id, revision) in reload {
            #if DEBUG
            await absorbWillReopenForTests?(id)
            #endif
            await reopen(id, ifCleanAt: revision)
        }
    }

    /// Closes and opens the tab's buffer again (dropping unsaved edits), keeping the caret's line. When the file can't
    /// be opened again, the tab closes and `error` says why.
    /// With `ifCleanAt` (a rescan's reload), a tab that has been edited since that revision isn't reloaded: it gets the
    /// disk-changed question. Recovered edits keep their copy and their question across the reload.
    func reopen(_ id: CodeTab.ID, ifCleanAt revision: UInt64? = nil) async {
        guard let session, !closed, let index = tabSet.index(of: id), tabs[index].buffer != 0 else { return }
        if let revision, tabs[index].dirty || tabs[index].revision != revision {
            tabSet[index].notice = .diskChanged
            return
        }
        let isActive = id == activeTab
        if isActive { view?.discardMarkedText(); keepViewState() }
        let old = tabs[index]
        try? session.close(buffer: old.buffer)
        tabSet[index].buffer = 0
        caches[id] = nil
        if isActive { bindView() }
        let recovered = old.notice == .recovered
        if !recovered { removeRecovery(old.path) }
        let result = await Self.offMain { try session.open(path: old.path) }
        guard !closed, let index = tabSet.index(of: id), tabs[index].buffer == 0 else {
            if case .success(let info) = result, !tabs.contains(where: { $0.buffer == info.buffer }) { try? session.close(buffer: info.buffer) }
            return
        }
        switch result {
        case .success(let info):
            let cache = CodeLineCache(session: session, buffer: info.buffer, lineCount: info.lineCount)
            let line = min(old.selections.first?.head.line ?? 0, max(1, info.lineCount) - 1)
            let col = min(old.selections.first?.head.col ?? 0, UInt32(cache.line(line)?.text.utf16.count ?? 0))
            tabSet[index].buffer = info.buffer
            tabSet[index].revision = info.revision
            tabSet[index].kind = info.kind
            tabSet[index].dirty = info.dirty
            tabSet[index].notice = recovered && info.kind == .text ? .recovered : Self.notice(for: info)
            tabSet[index].selections = [CodeSel(caret: CodePos(line: line, col: col))]
            caches[id] = info.kind == .binary ? nil : cache
            if id == activeTab { bindView() }
        case .failure(let error):
            // The old buffer is closed: the tab can't stay on it.
            let before = tabSet
            tabSet.close(id)
            closeBuffers(droppedSince: before)
            self.error = CodeFailure.message(for: error)
        }
    }
}
