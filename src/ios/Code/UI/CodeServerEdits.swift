import SwiftUI

/// A language server's edit reaching the person's files (Phase 5 Tasks 8b and 9b): only through the engine's two steps,
/// the preview (`SE_LSP_PREVIEW_EDIT`, every change whole) and the apply of exactly that preview by its handle
/// (`SE_LSP_APPLY`), both off the main thread and both the person's own (a tap on Preview and on Apply; Format is the one
/// edit applied with no sheet, `CodeFormat.swift`). The engine enforces the hard rules (project paths only, never .git,
/// all or nothing, stale checks, no server command, no apply without a preview); this side shows the truth and refreshes
/// what changed: each open buffer from the engine's answer (one undo step each), renamed tabs follow their files, the
/// Files tree shows new names. Nothing here is reachable from Senko's tools or the model. Android twin:
/// code/ui/CodeServerEdits.kt.
extension CodeWorkspaceModel {
    /// The preview of a held edit (its handle is used up).
    func previewServerEdit(_ handle: String) async -> Result<CodeEditPreview, CodeEditRefusal> {
        guard !closed, let language else { return .failure(.closed) }
        return await language.previewEdit(handle: handle)
    }

    /// Applies exactly `preview` (by its handle only). On success the open buffers take the engine's answer; on
    /// `applyIncomplete` every open buffer is read again (the engine put back what it could).
    func applyServerEdit(_ preview: CodeEditPreview) async -> Result<CodeApplyAnswer, CodeEditRefusal> {
        guard !closed, let language else { return .failure(.closed) }
        view?.discardMarkedText()
        keepViewState()
        let result = await language.applyEdit(preview: preview.preview)
        switch result {
        case .success(let answer):
            absorbApplied(answer, preview: preview)
        case .failure(let refusal) where refusal.code == "applyIncomplete":
            refreshOpenBuffers()
            refreshTree(for: preview)
        case .failure:
            break
        }
        return result
    }

    /// The named files that have no open tab (a stale one's copy on the machine is what the server read).
    func closedPaths(_ paths: [String]) -> Set<String> {
        Set(paths.filter { path in !tabs.contains { $0.path == path && $0.buffer != 0 } })
    }

    /// An apply went through: renamed tabs follow their files, each open buffer takes its new revision from the answer
    /// and shows its new text, the tree shows created and renamed files.
    func absorbApplied(_ answer: CodeApplyAnswer, preview: CodeEditPreview) {
        guard !closed else { return }
        for file in preview.files where file.op == .rename {
            guard let to = file.newPath else { continue }
            tabSet.renamed(from: file.path, to: to)
            navigation.renamed(from: file.path, to: to)
        }
        for file in answer.files {
            guard let buffer = file.buffer, buffer != 0, let index = tabs.firstIndex(where: { $0.buffer == buffer }) else { continue }
            if tabs[index].path != file.path { tabSet[index].path = file.path }
            refreshBuffer(at: index, revision: file.revision)
        }
        refreshTree(for: preview)
        autosave.touched()
        senko?.refreshContextLine()
        if !diagnostics.all.isEmpty { refreshDiagnosticsSoon() }
    }

    /// Every open buffer read again from the engine (after an apply that couldn't put everything back).
    func refreshOpenBuffers() {
        guard !closed, let session else { return }
        for index in tabs.indices where tabs[index].buffer != 0 && tabs[index].kind != .binary {
            guard let info = try? session.info(buffer: tabs[index].buffer) else { continue }
            refreshBuffer(at: index, revision: info.revision)
        }
        senko?.refreshContextLine()
    }

    /// The tab at `index` shows its buffer at `revision` (the engine's), its lines read again.
    private func refreshBuffer(at index: Int, revision: UInt64) {
        let id = tabs[index].id
        if pendingAccept?.tab == id { cancelPendingAccept() }
        let isShown = id == activeTab && !peekShown
        if isShown { view?.discardMarkedText() }
        let info = try? session?.info(buffer: tabs[index].buffer)
        // Never back past what the engine has now (typing may have landed since the apply answered).
        tabSet[index].revision = max(revision, info?.revision ?? revision)
        tabSet[index].dirty = info?.dirty ?? true
        tabSet[index].preview = false
        if let language = info?.language { tabSet[index].language = language }
        if case .saveFailed = tabSet[index].notice { tabSet[index].notice = nil }
        if let cache = caches[id] {
            cache.reset(lineCount: info?.lineCount ?? cache.lineCount)
            if isShown, let view, view.cache === cache { view.documentChanged() }
        }
    }

    private func refreshTree(for preview: CodeEditPreview) {
        var folders = Set<String>()
        for file in preview.files where file.op != .edit {
            folders.insert(tree.parent(of: file.path))
            if let newPath = file.newPath { folders.insert(tree.parent(of: newPath)) }
        }
        let shown = folders.filter { $0.isEmpty || tree.isExpanded($0) }
        if !shown.isEmpty { tree.refresh(Array(shown)) }
    }
}
