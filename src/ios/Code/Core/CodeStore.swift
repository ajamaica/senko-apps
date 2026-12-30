import Foundation

/// Code's records in app data: the registry of recent projects (`registry.json`) and each project's editor state
/// (`<id>/state.json`), never inside a project folder. Projects live in `library` (the shared `Code` folder the agent
/// sees as /var/senko/shared/Code) or wherever the user opened a folder (a security-scoped bookmark, kept here).
///
/// A project's id is an extended attribute on its folder (`OfficeDocumentID.codeProjects`: `com.usesenko.code.id`,
/// stamped `com.usesenko.code.inode`): a rename or a move keeps it, a copy gets a new one. Storage that can't hold
/// attributes keeps the id only here, with the project's location. The store writes no file inside a project: it makes
/// and names project folders, and moves deleted ones to the trash. Android twin: code/core/CodeStore.kt.
/// How a folder's security scope is started and stopped: the URL's own by default; tests count the calls.
struct CodeFolderAccess: Sendable {
    let start: @Sendable (URL) -> Bool
    let stop: @Sendable (URL) -> Void

    static let securityScoped = CodeFolderAccess(start: { $0.startAccessingSecurityScopedResource() },
                                                 stop: { $0.stopAccessingSecurityScopedResource() })
}

struct CodeStore: Sendable {
    let library: URL
    let appData: URL
    /// Deleted projects, and each project's own trash (`<id>/`), on the library's volume.
    let trash: URL

    /// The id attributes: `OfficeDocumentID.codeProjects`; tests pass keys the file system refuses, as storage
    /// without attributes.
    let ids: OfficeDocumentID
    /// Every look at a bookmarked folder (stat, attributes, a bookmark refresh) runs inside its security scope.
    let access: CodeFolderAccess
    static let maxNameBytes = 128

    init(library: URL, appData: URL, trash: URL, ids: OfficeDocumentID = .codeProjects,
         access: CodeFolderAccess = .securityScoped) {
        self.library = library
        self.appData = appData
        self.trash = trash
        self.ids = ids
        self.access = access
    }

    /// The app's: the shared `Code` folder, Application Support/Code, and a trash in the App Group's private folder
    /// (the library's volume, never shown in Files).
    static func applicationStore() -> CodeStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if DEBUG
        // UI tests (`-codeTestFolder <uuid>`): a store of their own, like Images' `-imagesTestFolder`.
        if let value = UserDefaults.standard.string(forKey: "codeTestFolder"), let id = UUID(uuidString: value) {
            let base = support.appendingPathComponent("CodeTests", isDirectory: true).appendingPathComponent(id.uuidString)
            // `-codeTestSharedLibrary YES`: projects in the shared library the runtime sees, so the shell runs there
            // (command and approval cards); the rest of the store stays the test's own.
            let shared = UserDefaults.standard.string(forKey: "codeTestSharedLibrary") == "YES"
            return CodeStore(library: shared ? AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Code", isDirectory: true)
                                             : base.appendingPathComponent("Library", isDirectory: true),
                             appData: base.appendingPathComponent("AppData", isDirectory: true),
                             trash: base.appendingPathComponent("Trash", isDirectory: true))
        }
        #endif
        return CodeStore(library: AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Code", isDirectory: true),
                         appData: support.appendingPathComponent("Code", isDirectory: true),
                         trash: SenkoPaths.configRoot.appendingPathComponent("CodeTrash", isDirectory: true))
    }

    // MARK: Recents

    /// Every recent project, most recently opened first. A library folder renamed or moved within the library is found
    /// by its id; one whose folder is gone is dropped. An opened folder whose bookmark can't be resolved stays (it
    /// shows Reconnect); one that resolves to nothing is dropped.
    func recents() throws -> [CodeRecent] {
        let saved = loadRegistry()
        let current = saved.compactMap(reconcile)
        if current != saved { try saveRegistry(current) }
        return current.sorted { $0.lastOpened > $1.lastOpened }
    }

    /// Where each recent lives, for the library's rows: an opened folder's parent folder name, and whether it can be
    /// reached now (a bookmark that no longer resolves shows Reconnect). Library projects are always reachable.
    func place(of recent: CodeRecent) -> (folder: String?, reachable: Bool) {
        guard case .bookmark(let data) = recent.location else { return (nil, true) }
        guard let (url, _) = try? resolveBookmark(data) else { return (nil, false) }
        let reachable = accessing(url) { Self.isFolder(url) }
        return (url.deletingLastPathComponent().lastPathComponent, reachable)
    }

    /// The names already used in the library (folders, visible or not, and the library recents), so a new project or
    /// a clone suggests a free one.
    func libraryNames() -> Set<String> {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
        let titles = loadRegistry().flatMap { recent -> [String] in
            if case .library(let name) = recent.location { return [name] + [recent.pendingName].compactMap { $0 } }
            return []
        }
        return Set(folders).union(titles)
    }

    func recent(_ id: CodeProjectID) -> CodeRecent? {
        loadRegistry().first { $0.id == id }
    }

    /// A new empty project folder in the library.
    func create(name: String) throws -> CodeRecent {
        try Self.checkName(name)
        try makeLibrary()
        let url = library.appendingPathComponent(name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CodeFailure.nameTaken }
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
        catch { throw CodeFailure.storage("create failed") }
        return try remember(url, location: .library(name: name))
    }

    /// A folder already in the library (a finished clone, a copy made in Files) as a recent.
    func addLibraryFolder(name: String) throws -> CodeRecent {
        let url = library.appendingPathComponent(name, isDirectory: true)
        guard Self.isFolder(url) else { throw CodeFailure.storage("missing folder") }
        return try remember(url, location: .library(name: name))
    }

    /// A folder the user picked. One directly in the library is kept by name; any other by a bookmark. The caller
    /// holds the folder's security scope.
    func addFolder(_ url: URL) throws -> CodeRecent {
        guard Self.isFolder(url) else { throw CodeFailure.invalidPath }
        if Self.key(url.deletingLastPathComponent()) == Self.key(library) {
            return try remember(url, location: .library(name: url.lastPathComponent))
        }
        let bookmark: Data
        do { bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) }
        catch { throw CodeFailure.storage("bookmark failed") }
        return try remember(url, location: .bookmark(bookmark))
    }

    /// The project's folder now. A library project is found by id when its folder moved; a bookmark that can't be
    /// resolved or refreshed is `.bookmarkStale`. The caller starts and stops a bookmarked folder's security scope.
    func resolve(_ recent: CodeRecent) throws -> URL {
        switch recent.location {
        case .library(let name):
            let url = library.appendingPathComponent(name, isDirectory: true)
            if Self.isFolder(url), ids.stored(on: url) == recent.id.raw || ids.stored(on: url) == nil { return url }
            if let found = ids.url(for: recent.id.raw, in: library) {
                try update(recent.id) { $0.location = .library(name: found.lastPathComponent); $0.title = found.lastPathComponent }
                return found
            }
            throw CodeFailure.storage("missing folder")
        case .bookmark(let data):
            let (url, refreshed) = try resolveBookmark(data)
            if let refreshed { try update(recent.id) { $0.location = .bookmark(refreshed) } }
            return url
        }
    }

    func projectID(of url: URL) -> CodeProjectID? {
        ids.stored(on: url).map { CodeProjectID(raw: $0) }
    }

    /// Marks the project opened now.
    func touch(_ id: CodeProjectID, isGit: Bool? = nil) throws {
        try update(id) { recent in
            recent.lastOpened = Date()
            if let isGit { recent.isGit = isGit }
        }
    }

    /// The branch a `.git/HEAD` names (`ref: refs/heads/<branch>`), or a detached HEAD's short hash.
    static func branch(head: String) -> String? {
        let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref:") {
            let ref = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
            let name = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            return name.isEmpty ? nil : name
        }
        guard line.count >= 7, line.allSatisfy(\.isHexDigit) else { return nil }
        return String(line.prefix(7))
    }

    /// Renames a library project's folder (and its title); an opened folder keeps its name and changes title only.
    func renameProject(_ id: CodeProjectID, to name: String) throws {
        try Self.checkName(name)
        guard let recent = recent(id) else { throw CodeFailure.notOpen }
        guard case .library = recent.location else {
            try update(id) { $0.title = name }
            return
        }
        let from = try resolve(recent)
        let to = library.appendingPathComponent(name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: to.path) else { throw CodeFailure.nameTaken }
        do { try FileManager.default.moveItem(at: from, to: to) }
        catch { throw CodeFailure.storage("rename failed") }
        try update(id) { $0.location = .library(name: name); $0.title = name }
    }

    /// Renames a project that is open. Its title changes now; a library project's folder can't move while the engine has
    /// it, so that waits for `settleName`.
    func renameOpenProject(_ id: CodeProjectID, to name: String) throws {
        try Self.checkName(name)
        guard let recent = recent(id) else { throw CodeFailure.notOpen }
        guard case .library(let folder) = recent.location else {
            try update(id) { $0.title = name }
            return
        }
        guard name == folder || name == recent.pendingName || !libraryNames().contains(name) else { throw CodeFailure.nameTaken }
        try update(id) { $0.title = name; $0.pendingName = name == folder ? nil : name }
    }

    /// Gives a library project's folder the name it took while open (nobody holds it now). A name taken since leaves the
    /// folder's own.
    func settleName(_ id: CodeProjectID) {
        guard let recent = recent(id), let name = recent.pendingName else { return }
        try? update(id) { $0.pendingName = nil }
        do { try renameProject(id, to: name) } catch {
            guard case .library(let folder) = recent.location else { return }
            try? update(id) { $0.title = folder }
        }
    }

    /// Removes a library project's folder from this device and forgets it; an opened folder is only forgotten (it is
    /// the user's). The folder first moves out of the library in one step (so it is gone from the library at once,
    /// whatever happens next), then is removed; a removal cut short is finished by `purgeTrash`.
    func deleteProject(_ id: CodeProjectID) throws {
        guard let recent = recent(id) else { return }
        if case .library = recent.location, let url = try? resolve(recent) {
            let bin = trash.appendingPathComponent("Projects", isDirectory: true)
            let moved = bin.appendingPathComponent("\(id.raw.uuidString)-\(url.lastPathComponent)")
            do {
                try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: url, to: moved)
            } catch { throw CodeFailure.storage("delete failed") }
            try? FileManager.default.removeItem(at: moved)
        }
        try forget(id)
    }

    /// Drops the recent, its state and recovery copies, and its own trash (files deleted in it); the folder stays.
    func forget(_ id: CodeProjectID) throws {
        try saveRegistry(loadRegistry().filter { $0.id != id })
        try? FileManager.default.removeItem(at: stateFolder(id))
        try? FileManager.default.removeItem(at: trash.appendingPathComponent(id.raw.uuidString, isDirectory: true))
    }

    /// How long a file deleted in a project stays in its trash.
    static let trashDays = 30

    /// The library's load: deleted projects whose removal was cut short go, and so do files deleted in a project more
    /// than `trashDays` ago (by when they were moved there), except in projects open now (`keeping`). A project's trash
    /// that belongs to no recent goes too.
    func purgeTrash(keeping open: Set<CodeProjectID> = [], now: Date = Date()) {
        let files = FileManager.default
        try? files.removeItem(at: trash.appendingPathComponent("Projects", isDirectory: true))
        let known = Set(loadRegistry().map(\.id.raw.uuidString))
        // Without a registry to go by (missing, or kept aside unreadable), no project's trash counts as unknown.
        let registryKnown = FileManager.default.fileExists(atPath: registryURL.path) && !known.isEmpty
        let keep = Set(open.map(\.raw.uuidString))
        let cutoff = now.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        for bin in (try? files.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)) ?? [] {
            let name = bin.lastPathComponent
            guard UUID(uuidString: name) != nil, !keep.contains(name) else { continue }
            guard known.contains(name) else {
                if registryKnown { try? files.removeItem(at: bin) }
                continue
            }
            // The engine moves a deleted file to <trash>/<id>/<project folder name>/; a move changes the entry's
            // attribute time, not its content time.
            for folder in (try? files.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil)) ?? [] {
                let entries = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.attributeModificationDateKey])) ?? []
                for entry in entries {
                    let moved = (try? entry.resourceValues(forKeys: [.attributeModificationDateKey]))?.attributeModificationDate
                    if let moved, moved < cutoff { try? files.removeItem(at: entry) }
                }
            }
        }
    }

    // MARK: Recovery copies

    /// A project's recovery copies (`SE_SAVE_COPY` of edits a close couldn't save): `<app data>/<id>/recovery/`, outside
    /// every project and never shown in Files, with `index.json` naming each copy's project-relative path.
    /// Also named to the engine when the project opens: it is the one folder `SE_SAVE_COPY` may write to.
    func recoveryFolder(_ id: CodeProjectID) -> URL {
        stateFolder(id).appendingPathComponent("recovery", isDirectory: true)
    }

    private func recoveryIndex(_ id: CodeProjectID) -> [String: String] {
        let file = recoveryFolder(id).appendingPathComponent("index.json")
        guard let data = try? Data(contentsOf: file) else { return [:] }
        guard let index = try? JSONDecoder().decode([String: String].self, from: data) else {
            // Kept aside, not overwritten by the next write: the copies it names can still be found by hand.
            try? FileManager.default.moveItem(at: file, to: recoveryFolder(id).appendingPathComponent("index-unreadable-\(UUID().uuidString).json"))
            return [:]
        }
        return index
    }

    private func saveRecoveryIndex(_ index: [String: String], _ id: CodeProjectID) throws {
        let folder = recoveryFolder(id)
        if index.isEmpty {
            // The folder goes only once nothing else is in it (an index kept aside stays).
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("index.json"))
            if ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty {
                try? FileManager.default.removeItem(at: folder)
            }
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(index).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
    }

    /// Where `path`'s recovery copy is written (its folder made), recorded in the index.
    func recoveryURL(for path: String, in id: CodeProjectID) throws -> URL {
        Self.recoveryLock.lock()
        defer { Self.recoveryLock.unlock() }
        var index = recoveryIndex(id)
        let name = index.first { $0.value == path }?.key ?? "\(UUID().uuidString).txt"
        index[name] = path
        do { try saveRecoveryIndex(index, id) } catch { throw CodeFailure.storage("recovery not saved") }
        return recoveryFolder(id).appendingPathComponent(name)
    }

    /// Every recovery copy that exists, by project-relative path.
    func recoveries(in id: CodeProjectID) -> [String: URL] {
        Self.recoveryLock.lock()
        defer { Self.recoveryLock.unlock() }
        var out: [String: URL] = [:]
        for (name, path) in recoveryIndex(id) {
            let url = recoveryFolder(id).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { out[path] = url }
        }
        return out
    }

    func removeRecovery(for path: String, in id: CodeProjectID) {
        removeRecoveries(in: id) { $0 == path }
    }

    /// An in-app delete of `path` (a file or a folder): the copies of every file at or under it go, open in a tab or
    /// not, so nothing comes back at the next open.
    func removeRecoveries(under path: String, in id: CodeProjectID) {
        removeRecoveries(in: id) { codePath($0, isWithin: path) }
    }

    /// A rename or move from `from` to `to`: copies of files at or under it follow, so Keep mine applies to the file
    /// as it is named now.
    func moveRecoveries(from: String, to: String, in id: CodeProjectID) {
        Self.recoveryLock.lock()
        defer { Self.recoveryLock.unlock() }
        var index = recoveryIndex(id)
        for (name, path) in index where codePath(path, isWithin: from) { index[name] = to + path.dropFirst(from.count) }
        try? saveRecoveryIndex(index, id)
    }

    private func removeRecoveries(in id: CodeProjectID, where match: (String) -> Bool) {
        Self.recoveryLock.lock()
        defer { Self.recoveryLock.unlock() }
        var index = recoveryIndex(id)
        for (name, recorded) in index where match(recorded) {
            try? FileManager.default.removeItem(at: recoveryFolder(id).appendingPathComponent(name))
            index[name] = nil
        }
        try? saveRecoveryIndex(index, id)
    }

    /// The recovery indexes are read and written from the coordinator and, for renames and deletes, synchronously from
    /// the workspace: one at a time.
    private static let recoveryLock = NSLock()

    /// The project's own trash folder, made on first use.
    func trash(for id: CodeProjectID) throws -> URL {
        let url = trash.appendingPathComponent(id.raw.uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        catch { throw CodeFailure.storage("trash failed") }
        return url
    }

    // MARK: State

    func state(for id: CodeProjectID) -> CodeProjectState {
        guard let data = try? Data(contentsOf: stateFolder(id).appendingPathComponent("state.json")),
              let state = try? JSONDecoder().decode(CodeProjectState.self, from: data) else { return CodeProjectState() }
        return state
    }

    func saveState(_ state: CodeProjectState, for id: CodeProjectID) throws {
        let folder = stateFolder(id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: folder.appendingPathComponent("state.json"), options: .atomic)
        } catch { throw CodeFailure.storage("state not saved") }
    }

    // MARK: Names

    /// A project name: a new top-level folder's (as SE_CLONE_START): not empty, not hidden, no slashes, at most 128
    /// bytes.
    static func checkName(_ name: String) throws {
        let bytes = name.utf8.count
        guard bytes > 0, bytes <= maxNameBytes, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0"),
              name.trimmingCharacters(in: .whitespacesAndNewlines) == name else { throw CodeFailure.invalidName }
    }

    // MARK: Plumbing

    private var registryURL: URL { appData.appendingPathComponent("registry.json") }

    private func stateFolder(_ id: CodeProjectID) -> URL {
        appData.appendingPathComponent(id.raw.uuidString, isDirectory: true)
    }

    private struct Registry: Codable {
        var version = 1
        var recents: [CodeRecent]
    }

    /// The recents. A registry that exists but can't be read (a newer build's, a damaged write) is kept aside as
    /// `registry-unreadable.json` before anything replaces it, so its bookmarks can still be found.
    private func loadRegistry() -> [CodeRecent] {
        guard let data = try? Data(contentsOf: registryURL) else { return [] }
        guard let registry = try? JSONDecoder().decode(Registry.self, from: data) else {
            let aside = appData.appendingPathComponent("registry-unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: registryURL, to: aside)
            return []
        }
        return registry.recents
    }

    private func saveRegistry(_ recents: [CodeRecent]) throws {
        do {
            try FileManager.default.createDirectory(at: appData, withIntermediateDirectories: true)
            try JSONEncoder().encode(Registry(recents: recents)).write(to: registryURL, options: .atomic)
        } catch { throw CodeFailure.storage("registry not saved") }
    }

    private func update(_ id: CodeProjectID, _ change: (inout CodeRecent) -> Void) throws {
        var recents = loadRegistry()
        guard let index = recents.firstIndex(where: { $0.id == id }) else { return }
        change(&recents[index])
        try saveRegistry(recents)
    }

    /// Reads (or assigns) `url`'s id and records the recent, opened now. A folder already recorded keeps its entry.
    /// An id that a different, still existing folder is registered under (a copy made away from its original, which
    /// `OfficeDocumentID` can't tell from a move) is replaced by a new one; a folder whose old location is gone was
    /// moved and keeps it. On storage without attributes, a folder recorded at the same place keeps its registry id.
    private func remember(_ url: URL, location: CodeProjectLocation) throws -> CodeRecent {
        var recents = loadRegistry()
        let here = Self.key(url)
        let raw: UUID
        if let stored = ids.stored(on: url) {
            if recents.contains(where: { $0.id.raw == stored && isElsewhere($0, than: here) }) {
                raw = UUID()
                ids.store(raw, on: url)
            } else {
                raw = ids.id(for: url)
            }
        } else if let known = recents.first(where: { withCurrentFolder($0, Self.key) == here }) {
            raw = known.id.raw
            ids.store(raw, on: url)
        } else {
            raw = UUID()
            ids.store(raw, on: url)
        }
        let id = CodeProjectID(raw: raw)
        var recent = CodeRecent(id: id, title: url.lastPathComponent, location: location, lastOpened: Date(),
                                isGit: Self.isGit(url))
        if let renamed = recents.first(where: { $0.id == id && $0.pendingName != nil }) {
            recent.title = renamed.title
            recent.pendingName = renamed.pendingName
        }
        if let index = recents.firstIndex(where: { $0.id == id }) { recents[index] = recent } else { recents.append(recent) }
        try saveRegistry(recents)
        return recent
    }

    /// Whether `recent`'s folder still exists somewhere other than `path`, carrying its id.
    private func isElsewhere(_ recent: CodeRecent, than path: String) -> Bool {
        withCurrentFolder(recent) { folder in Self.key(folder) != path && ids.stored(on: folder) == recent.id.raw } ?? false
    }

    /// `body` on `recent`'s folder at its recorded location, when it exists there (no search, no registry change); nil
    /// when it doesn't. A bookmarked folder's security scope is held for the existence check and `body`, and stopped on
    /// every path.
    private func withCurrentFolder<T>(_ recent: CodeRecent, _ body: (URL) -> T) -> T? {
        switch recent.location {
        case .library(let name):
            let url = library.appendingPathComponent(name, isDirectory: true)
            return Self.isFolder(url) ? body(url) : nil
        case .bookmark(let data):
            guard let (url, _) = try? resolveBookmark(data) else { return nil }
            return accessing(url) { Self.isFolder(url) ? body(url) : nil }
        }
    }

    /// Runs `body` inside `url`'s security scope (`access`), stopped on every path.
    private func accessing<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let started = access.start(url)
        defer { if started { access.stop(url) } }
        return try body()
    }

    /// A folder's identity: its standardized, symlink-resolved path.
    static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func reconcile(_ recent: CodeRecent) -> CodeRecent? {
        var recent = recent
        switch recent.location {
        case .library(let name):
            let url = library.appendingPathComponent(name, isDirectory: true)
            let stored = Self.isFolder(url) ? ids.stored(on: url) : nil
            if Self.isFolder(url), stored == recent.id.raw {
                recent.isGit = Self.isGit(url)
            } else if let found = ids.url(for: recent.id.raw, in: library) {
                recent.location = .library(name: found.lastPathComponent)
                recent.title = found.lastPathComponent
                recent.isGit = Self.isGit(found)
            } else if Self.isFolder(url), stored == nil {
                recent.isGit = Self.isGit(url) // storage without attributes: the id is the registry's
            } else {
                return nil
            }
        case .bookmark(let data):
            guard let (url, refreshed) = try? resolveBookmark(data) else { return recent }
            let isGit: Bool? = accessing(url) { Self.isFolder(url) ? Self.isGit(url) : nil }
            guard let isGit else { return nil }
            recent.isGit = isGit
            // A title the user set is kept while the bookmark stays as it is; a refreshed one (the folder moved or was
            // renamed) takes the folder's name.
            if let refreshed {
                recent.location = .bookmark(refreshed)
                recent.title = url.lastPathComponent
            }
        }
        return recent
    }

    private func makeLibrary() throws {
        do { try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true) }
        catch { throw CodeFailure.storage("library not made") }
    }

    /// The bookmark's folder, and fresh bookmark data when the old one was stale. `.bookmarkStale` when it can't be
    /// resolved, or is stale and can't be refreshed.
    func resolveBookmark(_ data: Data) throws -> (URL, Data?) {
        var stale = false
        let url: URL
        do { url = try URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) }
        catch { throw CodeFailure.bookmarkStale }
        guard stale else { return (url, nil) }
        guard let fresh = accessing(url, { try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) }) else {
            throw CodeFailure.bookmarkStale
        }
        return (url, fresh)
    }

    static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    static func isGit(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
    }
}
