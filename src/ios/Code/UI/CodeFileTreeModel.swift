import SwiftUI

/// What the Files tree shows: the root and the expanded folders, one `SE_LIST_DIR` level each (ignore rules and
/// confinement are the engine's). Only expanded folders' listings are kept; collapsing a folder drops it and everything
/// under it. The workspace model lists folders through its session and saves `expanded` in the project's state.
/// Android twin: code/ui/CodeFileTree.kt (`CodeFileTreeState`).
@MainActor @Observable
final class CodeFileTreeModel {
    /// One visible row: an entry and how deep it sits (0 is the root's level).
    struct Row: Identifiable, Hashable {
        /// A quiet line under a folder instead of its entries.
        enum Note: Hashable { case linkInPath }

        let entry: CodeEntry
        let depth: Int
        /// Set on a note row (its entry is the folder it is about).
        var note: Note? = nil
        var id: String { note == nil ? entry.path : entry.path + "\u{0}link" }
        var name: String { (entry.path as NSString).lastPathComponent }
    }

    private(set) var rows: [Row] = []
    /// Expanded folders (never "", the root is always shown).
    private(set) var expanded: Set<String> = []
    /// A row the breadcrumb asked to show; the view scrolls to it and clears it.
    var revealed: String?
    private var listings: [String: [CodeEntry]] = [:]
    /// Expanded folders whose listing answered `linkInPath` (a folder on the way became a link): a quiet row says so.
    private var linkFolders: Set<String> = []
    /// Lists one folder (the session's `listDir`); nil before the project is open.
    @ObservationIgnored var list: ((String) throws -> [CodeEntry])?

    /// Lists the root and the saved expanded folders that still list (a folder that's gone is forgotten).
    func load(expanded saved: [String]) {
        listings = [:]
        expanded = []
        linkFolders = []
        listings[""] = (try? list?("")) ?? []
        for folder in saved.sorted(by: { $0.split(separator: "/").count < $1.split(separator: "/").count })
        where folder != "" && listings[parent(of: folder)] != nil {
            if let entries = listing(folder) {
                listings[folder] = entries
                expanded.insert(folder)
            }
        }
        rebuild()
    }

    /// `folder`'s entries; a folder that is now a link lists as empty and is marked for the quiet row; nil when it
    /// couldn't be listed otherwise.
    private func listing(_ folder: String) -> [CodeEntry]? {
        do {
            let entries = try list?(folder)
            linkFolders.remove(folder)
            return entries
        } catch CodeFailure.linkInPath {
            linkFolders.insert(folder)
            return []
        } catch {
            linkFolders.remove(folder)
            return nil
        }
    }

    func isExpanded(_ folder: String) -> Bool { expanded.contains(folder) }

    func toggle(_ folder: String) {
        if expanded.contains(folder) { collapse(folder) } else { expand(folder) }
    }

    /// Lists `folder` one level and shows its entries. False when it couldn't be listed.
    @discardableResult
    func expand(_ folder: String) -> Bool {
        guard !folder.isEmpty, let entries = listing(folder) else { return false }
        listings[folder] = entries
        expanded.insert(folder)
        rebuild()
        return true
    }

    func collapse(_ folder: String) {
        for path in expanded where codePath(path, isWithin: folder) {
            expanded.remove(path)
            listings[path] = nil
            linkFolders.remove(path)
        }
        rebuild()
    }

    /// Expands every folder down to `path` (a folder or a file) and asks the view to scroll to it.
    func reveal(_ path: String) {
        var folder = ""
        for part in parent(of: path).split(separator: "/") {
            folder = folder.isEmpty ? String(part) : folder + "/" + part
            if !expanded.contains(folder), !expand(folder) { break }
        }
        revealed = path
    }

    /// Lists the shown folders among `folders` again ("" is the root).
    func refresh(_ folders: some Sequence<String>) {
        var changed = false
        for folder in Set(folders) where listings[folder] != nil {
            if let entries = listing(folder) {
                listings[folder] = entries
            } else {
                // Gone: forget it and what was under it.
                collapse(folder)
            }
            changed = true
        }
        if changed { rebuild() }
    }

    /// `from` moved to `to`: expanded folders under it follow, and both parents list again.
    func moved(from: String, to: String) {
        let moved = expanded.filter { codePath($0, isWithin: from) }
        for path in moved {
            expanded.remove(path)
            listings[path] = nil
        }
        for path in moved {
            let new = to + path.dropFirst(from.count)
            if let entries = listing(new) {
                listings[new] = entries
                expanded.insert(new)
            }
        }
        refresh([parent(of: from), parent(of: to)])
    }

    /// `path` was deleted: what was expanded under it is forgotten, and its parent lists again.
    func removed(_ path: String) {
        collapse(path)
        refresh([parent(of: path)])
    }

    func parent(of path: String) -> String { (path as NSString).deletingLastPathComponent }

    private func rebuild() {
        var out: [Row] = []
        func walk(_ folder: String, depth: Int) {
            for entry in listings[folder] ?? [] {
                out.append(Row(entry: entry, depth: depth))
                guard entry.dir, expanded.contains(entry.path) else { continue }
                if linkFolders.contains(entry.path) { out.append(Row(entry: entry, depth: depth + 1, note: .linkInPath)) }
                walk(entry.path, depth: depth + 1)
            }
        }
        walk("", depth: 0)
        rows = out
    }
}
