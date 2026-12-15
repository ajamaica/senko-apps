import SwiftUI

/// Project file operations, quick open and search results (`CodeWorkspaceModel`).
extension CodeWorkspaceModel {
    // MARK: Project files

    /// Whether deleting `path` drops unsaved edits (the confirmation says so first).
    func hasUnsavedTabs(under path: String) -> Bool {
        tabs.contains { $0.dirty && codePath($0.path, isWithin: path) }
    }

    /// A name typed for a new or renamed entry: one path component, never `.` or `..`, no slash (the engine would take
    /// it as a path).
    static func isEntryName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    /// Creates an empty file or folder `name` in `folder` ("" is the root) through the engine. A new file opens in a
    /// tab. False when the engine refused (`error` says why).
    @discardableResult
    func createEntry(named name: String, in folder: String, dir: Bool) async -> Bool {
        guard !closed, let session else { return false }
        guard Self.isEntryName(name) else {
            error = CodeFailure.invalidName.message
            return false
        }
        let path = Self.join(folder, name)
        do {
            try session.create(path, dir: dir)
        } catch {
            self.error = CodeFailure.message(for: error)
            return false
        }
        if folder.isEmpty || tree.isExpanded(folder) { tree.refresh([folder]) } else { tree.expand(folder) }
        if !dir { await open(path, preview: true) }
        return true
    }

    /// Renames `path` to `name` in the same folder.
    @discardableResult
    func renameEntry(_ path: String, to name: String) -> Bool {
        guard Self.isEntryName(name) else {
            error = CodeFailure.invalidName.message
            return false
        }
        return move(path, to: Self.join(tree.parent(of: path), name))
    }

    /// Moves `path` into `folder` ("" is the root), keeping its name.
    @discardableResult
    func moveEntry(_ path: String, into folder: String) -> Bool {
        move(path, to: Self.join(folder, (path as NSString).lastPathComponent))
    }

    /// Renames or moves through the engine; open tabs, expanded folders and recents follow, and the tree shows it.
    func move(_ from: String, to: String) -> Bool {
        guard !closed, let session, from != to else { return false }
        do {
            try session.rename(from, to: to)
        } catch {
            self.error = CodeFailure.message(for: error)
            return false
        }
        tabSet.renamed(from: from, to: to)
        navigation.renamed(from: from, to: to)
        // A renamed buffer takes its new name's language.
        for index in tabs.indices where tabs[index].buffer != 0 && codePath(tabs[index].path, isWithin: to) {
            if let info = try? session.info(buffer: tabs[index].buffer) { tabSet[index].language = info.language }
        }
        // The text view announces the active tab's file by its new name at once, not at the next bind.
        if let tab = active { view?.accessibilityLabel = tab.name }
        coordinator.moveRecoveries(from: from, to: to, in: project.id)
        recreatedForRecovery = Set(recreatedForRecovery.map { codePath($0, isWithin: from) ? to + $0.dropFirst(from.count) : $0 })
        tree.moved(from: from, to: to)
        tree.reveal(to)
        recentFiles = recentFiles.map { codePath($0, isWithin: from) ? to + $0.dropFirst(from.count) : $0 }
        return true
    }

    /// Moves `path` to the project's trash (the engine). Its tabs close, unsaved edits included (the view asked first),
    /// as the engine closes their buffers.
    @discardableResult
    func deleteEntry(_ path: String) -> Bool {
        do {
            try deleteEntryOrThrow(path)
            return true
        } catch {
            self.error = CodeFailure.message(for: error)
            return false
        }
    }

    /// `deleteEntry` that throws the engine's refusal instead of showing it (Senko's `file_delete` answers the model).
    func deleteEntryOrThrow(_ path: String) throws {
        guard !closed, let session else { throw CodeFailure.notOpen }
        if let index = activeIndex, codePath(tabs[index].path, isWithin: path) { view?.discardMarkedText() }
        let closed = try session.delete(path)
        let before = tabSet
        for tab in tabs where closed.contains(tab.buffer) || codePath(tab.path, isWithin: path) {
            tabSet.close(tab.id)
        }
        let open = Set(tabs.map(\.id))
        for tab in before.open where !open.contains(tab.id) {
            caches[tab.id] = nil
            // The engine closed the buffers under the deleted path; anything else is closed here.
            if tab.buffer != 0, !closed.contains(tab.buffer) { try? session.close(buffer: tab.buffer) }
        }
        if before.active != tabSet.active {
            if let next = activeTab { activate(next) } else { bindView() }
        }
        coordinator.removeRecoveries(under: path, in: project.id)
        recreatedForRecovery = recreatedForRecovery.filter { !codePath($0, isWithin: path) }
        tree.removed(path)
        recentFiles.removeAll { codePath($0, isWithin: path) }
    }

    /// Folders under `folder` (one level), for the Move picker.
    func folders(in folder: String) -> [CodeEntry] {
        ((try? session?.listDir(folder)) ?? []).filter(\.dir)
    }

    // MARK: Quick open

    /// Files matching `query` (the engine's `SE_FIND_FILES`, off the main actor and off the coordinator). With an empty
    /// query, recently opened files come first. Nil when a newer query was asked meanwhile: only the latest answer is
    /// shown.
    func quickOpen(_ query: String) async -> [CodeFileHit]? {
        findGeneration += 1
        let generation = findGeneration
        let found = (try? await coordinator.findFiles(query, in: project.id)) ?? []
        guard generation == findGeneration else { return nil }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return found }
        let recents = recentFiles.map { CodeFileHit(path: $0, score: 0, hits: []) }
        let recent = Set(recentFiles)
        return Array((recents + found.filter { !recent.contains($0.path) }).prefix(CodeCoordinator.quickOpenLimit))
    }

    // MARK: Search

    /// A search result: `path` in a preview tab with `selection` shown in the editor.
    func show(_ path: String, selection: CodeSel) async {
        await open(path, preview: true)
        guard let index = activeIndex, tabs[index].path == path else { return }
        tabSet[index].selections = [selection]
        tabSet[index].scrollLine = selection.head.line > 5 ? selection.head.line - 5 : 0
        if let view, let cache = caches[tabs[index].id], view.cache === cache {
            view.engineChanged(selections: [selection], changed: nil)
        }
    }

    /// The tabs a project replace changed (SE_REPLACE_ALL): each takes its new revision and shows the new text, unsaved;
    /// only the lines the engine says changed are read again.
    func absorbReplaced(_ changed: [CodeReplaced]) {
        guard let session else { return }
        for change in changed {
            guard let buffer = change.buffer, let index = tabs.firstIndex(where: { $0.buffer == buffer }) else { continue }
            tabSet[index].revision = change.revision
            tabSet[index].dirty = true
            tabSet[index].preview = false
            let cache = caches[tabs[index].id]
            if let lines = change.changed { cache?.apply(lines) }
            else if let info = try? session.info(buffer: buffer) { cache?.reset(lineCount: info.lineCount) }
            if tabs[index].id == activeTab, let view, let cache, view.cache === cache { view.documentChanged() }
        }
        if changed.contains(where: { $0.buffer != nil }) { autosave.touched() }
    }
}

extension CodeWorkspaceModel: CodeSearchHost {
    var projectID: CodeProjectID { project.id }

    /// Saves the dirty tabs, then reads the open files' folders again: a clean tab whose file changed on disk reloads, so
    /// the search and a replace in it see the same text.
    func flushForSearch() async {
        try? await autosave.flush()
        await foregrounded()
    }

    var openFiles: [String: CodeOpenFile] {
        Dictionary(tabs.filter { $0.buffer != 0 && $0.kind != .binary }.map {
            ($0.path, CodeOpenFile(revision: $0.revision, dirty: $0.dirty, editable: $0.kind == .text && $0.notice != .recovered))
        }, uniquingKeysWith: { first, _ in first })
    }

    func reloadReplaced(_ paths: [String]) {
        guard let session else { return }
        let changed = tabs.filter { paths.contains($0.path) && $0.buffer != 0 }.compactMap { tab -> CodeReplaced? in
            guard let info = try? session.info(buffer: tab.buffer), info.revision != tab.revision else { return nil }
            return CodeReplaced(path: tab.path, revision: info.revision, buffer: tab.buffer)
        }
        absorbReplaced(changed)
    }

    func replaceOpen(_ query: CodeQuery, with replacement: String, files: [String]) throws -> [CodeReplaced] {
        guard !closed, let session else { throw CodeFailure.notOpen }
        if let active, files.contains(active.path) { view?.discardMarkedText() }
        let changed = try session.replaceAll(query, with: replacement, files: files)
        absorbReplaced(changed)
        return changed
    }
}
