import Foundation

/// One row of the library: the recent, the parent folder of an opened folder, and whether it can be reached now.
struct CodeLibraryEntry: Identifiable, Hashable, Sendable {
    let recent: CodeRecent
    let folder: String?
    let reachable: Bool
    var id: CodeProjectID { recent.id }
}

/// How a clone is started and followed: the engine's SE_CLONE_* by default; tests drive the coordinator with their own.
protocol CodeCloneStarter: Sendable {
    func start(url: String, parent: URL, name: String, depth: UInt32) throws -> UInt64
    /// `auth` nil is the anonymous clone; `.github` lets the engine ask the credential provider for the token.
    func start(url: String, parent: URL, name: String, depth: UInt32, auth: CodeCloneAuth?) throws -> UInt64
    func poll(_ clone: UInt64) throws -> CodeCloneState
    func cancel(_ clone: UInt64)
}

extension CodeCloneStarter {
    /// Starters that only clone anonymously (tests): a GitHub clone is refused rather than made anonymous.
    func start(url: String, parent: URL, name: String, depth: UInt32, auth: CodeCloneAuth?) throws -> UInt64 {
        guard auth == nil else { throw CodeFailure.clone(.authRequired) }
        return try start(url: url, parent: parent, name: name, depth: depth)
    }
}

/// The engine's shallow clone (SE_CLONE_START/POLL/CANCEL): anonymous, or with `"auth":"github"`.
struct CodeEngineCloner: CodeCloneStarter {
    func start(url: String, parent: URL, name: String, depth: UInt32) throws -> UInt64 {
        try start(url: url, parent: parent, name: name, depth: depth, auth: nil)
    }

    func start(url: String, parent: URL, name: String, depth: UInt32, auth: CodeCloneAuth?) throws -> UInt64 {
        struct Answer: Decodable { let clone: UInt64 }
        return try CodeNative.run(.cloneStart, json: Self.request(url: url, parent: parent, name: name, depth: depth, auth: auth))
            .decode(Answer.self).clone
    }

    /// SE_CLONE_START's JSON: `"auth"` only for a GitHub clone (the engine refuses unknown fields and values).
    static func request(url: String, parent: URL, name: String, depth: UInt32, auth: CodeCloneAuth?) throws -> Data {
        struct Request: Encodable { let url: String; let parent: String; let name: String; let depth: UInt32; let auth: CodeCloneAuth? }
        return try CodeNative.encode(Request(url: url, parent: parent.path, name: name, depth: depth, auth: auth))
    }

    func poll(_ clone: UInt64) throws -> CodeCloneState {
        try CodeNative.run(.clonePoll, json: CodeNative.encode(["clone": clone])).decode(CodeCloneState.self)
    }

    func cancel(_ clone: UInt64) {
        _ = try? CodeNative.run(.cloneCancel, json: CodeNative.encode(["clone": clone]))
    }
}

/// The sole owner of Code's engine projects and of the project registry (on `ImagesCoordinator`'s model). Sessions are
/// leased: `open` takes a hold and `close` releases it. An unheld project stays open (reopening is cheap) until, past
/// `maxIdleOpen` open projects, the least recently used one with no holder and no open buffer is closed
/// (`CodeSession.closeIfIdle`, one step under the session's lock); `closeAll` and `forget` close outright. A bookmarked folder's security scope runs from `open` to `close`. Actor methods hold no
/// suspension point while they change engine or store state; a clone's polling runs outside the actor. Android twin:
/// code/core/CodeCoordinator.kt.
actor CodeCoordinator {
    static let shared: CodeCoordinator = {
        #if DEBUG
        // UI tests on GitHub's fixtures clone with no network (`CodeGitHubFixtures.Cloner`).
        if CodeGitHubFixtures.launchFolder != nil {
            return CodeCoordinator(store: CodeStore.applicationStore(), cloner: CodeGitHubFixtures.Cloner(), configuresEngine: true)
        }
        #endif
        return CodeCoordinator(store: CodeStore.applicationStore(), configuresEngine: true)
    }()
    /// The bridge allows 8 projects in the process; keep room under it.
    static let maxIdleOpen = 4
    static let cloneDepth: UInt32 = 50

    private struct Live {
        let session: CodeSession
        let root: URL
        let scoped: URL?
        var used: UInt64
    }

    nonisolated private let store: CodeStore
    private let cloner: CodeCloneStarter
    private let pollInterval: Duration
    private var live: [CodeProjectID: Live] = [:]
    private var clock: UInt64 = 0
    /// The app's coordinator configures the engine (`configureEngineOnce`); tests' coordinators leave it alone.
    private let configuresEngine: Bool
    private var engineConfigured = false

    init(store: CodeStore, cloner: CodeCloneStarter = CodeEngineCloner(), pollInterval: Duration = .milliseconds(200),
         configuresEngine: Bool = false) {
        self.store = store
        self.cloner = cloner
        self.pollInterval = pollInterval
        self.configuresEngine = configuresEngine
    }

    // MARK: Engine configuration

    /// The engine's folders: `stateDir` is `<appData>/Engine` (Application Support/Code/Engine for the app), where the
    /// engine keeps known hosts and git records. No Code shell can see or write it: the runtime's guest sees only its
    /// image and the folders bound into it (the App Group's memory, skills, shared files and MCP servers, a chat's own
    /// Library/SenkoChat folders, the folders the person mounted, and for a Code shell its project, private HOME and a
    /// /tmp under the app's temporary folder), and Application Support is none of them, nor can Files hand it out.
    /// `testRemoteRoot` (`<appData>/TestRemotes`, where UI tests keep `file://` remotes) only in DEBUG builds launched
    /// with `-codeTestRemotes`; never in release.
    /// The engine takes no `file://` remote whose path holds a space or a `%`, and Application Support has a space: for
    /// such an `appData` the test remotes live in `<Library>/CodeTestRemotes/<appData's parent folder>` instead (the test
    /// store's own id), still outside every folder a shell sees.
    static func engineFolders(appData: URL, arguments: [String] = ProcessInfo.processInfo.arguments) -> (stateDir: URL, testRemoteRoot: URL?) {
        let state = appData.appendingPathComponent("Engine", isDirectory: true)
        #if DEBUG
        if arguments.contains("-codeTestRemotes") {
            guard appData.path.contains(where: { $0.isWhitespace || $0 == "%" }) else {
                return (state, appData.appendingPathComponent("TestRemotes", isDirectory: true))
            }
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            return (state, library.appendingPathComponent("CodeTestRemotes", isDirectory: true)
                .appendingPathComponent(appData.deletingLastPathComponent().lastPathComponent, isDirectory: true))
        }
        #endif
        return (state, nil)
    }

    /// SE_CONFIGURE with these folders (made if missing; the state folder kept out of backups) and the credential
    /// provider registered. The engine keeps the last configuration.
    static func configureEngine(stateDir: URL, testRemoteRoot: URL?) throws {
        for folder in [stateDir, testRemoteRoot].compactMap({ $0 }) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        var state = stateDir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? state.setResourceValues(values)
        struct Request: Encodable { let stateDir: String; let testRemoteRoot: String? }
        let request = Request(stateDir: stateDir.path, testRemoteRoot: testRemoteRoot?.path)
        CodeCredentialProvider.register()
        _ = try CodeNative.run(.configure, json: CodeNative.encode(request))
    }

    /// Settings › Build machines: the engine configured before its first SSH call, even when no project was opened this
    /// launch. True once it is (a test coordinator, which never configures, answers false).
    func prepareEngine() -> Bool {
        configureEngineOnce()
        return engineConfigured
    }

    /// The app's coordinator configures the engine before its first engine call, once; with Code off nothing does.
    /// A failure is tried again on the next call (git and SSH actions answer `notConfigured` meanwhile).
    private func configureEngineOnce() {
        guard configuresEngine, !engineConfigured, CodeFeature.isEnabled else { return }
        let folders = Self.engineFolders(appData: store.appData)
        engineConfigured = (try? Self.configureEngine(stateDir: folders.stateDir, testRemoteRoot: folders.testRemoteRoot)) != nil
    }

    // MARK: Library

    func recents() throws -> [CodeRecent] { try store.recents() }

    func create(name: String) throws -> CodeRecent { try store.create(name: name) }

    /// A folder picked in Files: recorded with a bookmark (its scope is held while the bookmark is made).
    func openFolder(_ url: URL) throws -> CodeRecent {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try store.addFolder(url)
    }

    /// The recents with where each lives (`CodeStore.place(of:)`), most recently opened first.
    func library() throws -> [CodeLibraryEntry] {
        configureEngineOnce()
        #if DEBUG
        seedForUITests()
        seedGitForUITests()
        #endif
        store.purgeTrash(keeping: Set(live.keys))
        for recent in try store.recents() where recent.pendingName != nil { settleName(recent.id) }
        return try store.recents().map { recent in
            let place = store.place(of: recent)
            return CodeLibraryEntry(recent: recent, folder: place.folder, reachable: place.reachable)
        }
    }

    /// Names a new project or clone can't take (`CodeStore.libraryNames`).
    func libraryNames() -> Set<String> { store.libraryNames() }

    /// Reconnect: the folder picked again for a recent whose bookmark no longer resolves. The folder keeps its id when
    /// it carries one; a different folder becomes its own recent and the stale one is forgotten.
    func reconnect(_ id: CodeProjectID, to url: URL) throws -> CodeRecent {
        let recent = try openFolder(url)
        // The stale recent goes only when that loses nothing: kept edits or a workspace on it keep it listed.
        if recent.id != id, !forgetDiscardsEdits(id) { try? forget(id) }
        return recent
    }

    /// Clones `url` into the library as `name`, streaming the engine's states; finishes after `done` with the project
    /// recorded, or throws `.clone(failure)`. Ending the stream early cancels the clone. The project's settings keep
    /// `url` as its `origin` (the one URL fetch, pull and push use) and, for a GitHub clone, `identity` as its commit
    /// identity.
    func clone(url: String, name: String, auth: CodeCloneAuth? = nil,
               identity: CodeCommitIdentity? = nil) -> AsyncThrowingStream<CodeCloneState, Error> {
        let (stream, continuation) = AsyncThrowingStream<CodeCloneState, Error>.makeStream()
        let task = Task {
            await self.followClone(url: url, name: name, auth: auth, identity: identity, continuation: continuation)
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private nonisolated func followClone(url: String, name: String, auth: CodeCloneAuth?, identity: CodeCommitIdentity?,
                                         continuation: AsyncThrowingStream<CodeCloneState, Error>.Continuation) async {
        var clone: UInt64?
        do {
            try CodeStore.checkName(name)
            let parent = try await prepareCloneParent(name: name)
            let id = try cloner.start(url: url, parent: parent, name: name, depth: Self.cloneDepth, auth: auth)
            clone = id
            while true {
                try Task.checkCancellation()
                let state = try cloner.poll(id)
                continuation.yield(state)
                switch state.phase {
                case .done:
                    let recent = try await addCloned(name: name)
                    await Self.remember(url: url, identity: identity, for: recent.id, appData: store.appData)
                    continuation.finish()
                    return
                case .failed:
                    continuation.finish(throwing: CodeFailure.clone(state.failure ?? .io))
                    return
                default:
                    try await Task.sleep(for: pollInterval)
                }
            }
        } catch {
            // Any failure once the engine has the clone (a poll, recording the project, a cancel) stops it: nobody else
            // holds its id.
            if let clone { cloner.cancel(clone) }
            continuation.finish(throwing: error)
        }
    }

    private func prepareCloneParent(name: String) throws -> URL {
        configureEngineOnce()
        try FileManager.default.createDirectory(at: store.library, withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: store.library.appendingPathComponent(name).path) else {
            throw CodeFailure.nameTaken
        }
        return store.library
    }

    private func addCloned(name: String) throws -> CodeRecent { try store.addLibraryFolder(name: name) }

    /// A finished clone's settings: its URL as `origin`, and the commit identity when there is one and none was set.
    @MainActor
    private static func remember(url: String, identity: CodeCommitIdentity?, for id: CodeProjectID, appData: URL) {
        CodeProjectSettingsStore(root: appData).update(id) { settings in
            settings.remotes["origin"] = url
            if settings.commitIdentity == nil, let identity { settings.commitIdentity = identity }
        }
    }

    // MARK: Projects

    /// Opens the project (or returns the session already open) with its saved editor state.
    func open(_ id: CodeProjectID) throws -> (CodeSession, CodeProjectState) {
        configureEngineOnce()
        clock += 1
        if let entry = live[id], entry.session.isOpen {
            live[id]!.used = clock
            // Best effort, as for a new open: a registry that can't be written never leaves a hold no caller got.
            try? store.touch(id)
            entry.session.hold()
            return (entry.session, store.state(for: id))
        }
        if let stale = live.removeValue(forKey: id) { stale.scoped?.stopAccessingSecurityScopedResource() }
        store.settleName(id)
        guard let recent = store.recent(id) else { throw CodeFailure.notOpen }
        let root = try store.resolve(recent)
        var scoped: URL?
        if case .bookmark = recent.location, root.startAccessingSecurityScopedResource() { scoped = root }
        do {
            struct Request: Encodable { let root: String; let trash: String; let recovery: String }
            let request = Request(root: root.path, trash: try store.trash(for: id).path,
                                  recovery: store.recoveryFolder(id).path)
            let output = try CodeNative.run(.openProject, json: CodeNative.encode(request))
            let session = CodeSession(id: id, project: output.project)
            session.hold()
            live[id] = Live(session: session, root: root, scoped: scoped, used: clock)
            try? store.touch(id, isGit: CodeStore.isGit(root))
            closeIdleProjects(keeping: id)
            return (session, store.state(for: id))
        } catch {
            scoped?.stopAccessingSecurityScopedResource()
            throw error
        }
    }

    /// Saves the project's editor state in app data. A failed write keeps the last state and throws (the workspace's
    /// saver tries again on the next change).
    func saveState(_ state: CodeProjectState, for id: CodeProjectID) throws {
        try store.saveState(state, for: id)
    }

    /// The open project's current branch, read from `.git/HEAD` (read-only, never written; the engine has no read path
    /// for `.git`). A detached HEAD shows its short hash; nil without a readable HEAD.
    func gitBranch(_ id: CodeProjectID) -> String? {
        guard let root = live[id]?.root,
              let head = try? String(contentsOf: root.appendingPathComponent(".git/HEAD"), encoding: .utf8) else { return nil }
        return CodeStore.branch(head: head)
    }

    func listDir(_ id: CodeProjectID, _ rel: String) throws -> [CodeEntry] { try session(id).listDir(rel) }

    func rescan(_ id: CodeProjectID, dirs: [String]) throws -> [CodeChange] { try session(id).rescan(dirs: dirs) }

    func createEntry(_ rel: String, dir: Bool, in id: CodeProjectID) throws { try session(id).create(rel, dir: dir) }

    func rename(_ rel: String, to: String, in id: CodeProjectID) throws { try session(id).rename(rel, to: to) }

    /// Quick open's answers: at most this many rows.
    static let quickOpenLimit = 50

    /// Files matching `query` for quick open (SE_FIND_FILES), best first. The walk runs off the coordinator (and off
    /// the main actor), so quick-open keys never queue work behind it here.
    func findFiles(_ query: String, in id: CodeProjectID) async throws -> [CodeFileHit] {
        let session = try session(id)
        return try await Task.detached(priority: .userInitiated) { try session.findFiles(query, limit: Self.quickOpenLimit) }.value
    }

    // MARK: Project search

    /// Matches a page of project search holds at most (one poll of the engine's search job).
    static let searchPage = 500
    /// How often a running search job is polled.
    static let searchPoll: Duration = .milliseconds(50)

    /// Project search as the engine's streaming job (SE_SEARCH_START / POLL / STOP): pages in path order, each as soon as
    /// the engine has it, with the disk stamps of its files (what a project replace compares later). The polling runs
    /// off this actor and off the main actor, so typing goes on meanwhile; ending the stream early stops the job.
    func search(_ query: CodeQuery, replacement: String?, in id: CodeProjectID) -> AsyncThrowingStream<CodeSearchPage, Error> {
        let (stream, continuation) = AsyncThrowingStream<CodeSearchPage, Error>.makeStream()
        guard let entry = live[id] else {
            continuation.finish(throwing: CodeFailure.notOpen)
            return stream
        }
        let session = entry.session, root = entry.root, poll = Self.searchPoll
        let task = Task.detached(priority: .userInitiated) {
            var job: UInt64?
            do {
                // A file changed at or after this moment may have been read before or after the change: it gets no
                // stamp, so a replace skips it.
                let started = Date()
                let search = try session.searchStart(query, replacement: replacement)
                job = search
                while !Task.isCancelled {
                    let (matches, done, truncated, skipped) = try session.searchPoll(search, max: Self.searchPage)
                    if !matches.isEmpty || done {
                        let stamps = Self.stamps(Set(matches.map(\.path)), root: root)
                            .filter { $0.value.modified < started.addingTimeInterval(-Self.stampMargin) }
                        continuation.yield(CodeSearchPage(matches: matches, truncated: done && truncated, stamps: stamps,
                                                          skipped: done ? skipped : 0))
                    }
                    if done { job = nil; break }
                    // A full page means more are waiting: poll again at once.
                    if matches.count < Self.searchPage { try await Task.sleep(for: poll) }
                }
                if let job { session.searchStop(job) }
                continuation.finish()
            } catch {
                if let job { session.searchStop(job) }
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Searches stop with their stream (`search`); nothing else is running to cancel.
    func cancelSearch(_ id: CodeProjectID) {}

    /// The disk stamps of `paths` now; a missing file has none.
    func diskStamps(_ paths: [String], in id: CodeProjectID) -> [String: CodeDiskStamp] {
        guard let root = live[id]?.root else { return [:] }
        return Self.stamps(Set(paths), root: root)
    }

    /// A project replace in files no tab had open, one file at a time. At each file's turn: a tab that now has it open
    /// with unsaved edits (or read-only) skips it (`openNow`); its disk stamp is read right before its write and must
    /// still equal `files[path]`; then SE_REPLACE_ALL runs for that file alone. A file the engine refuses (read-only: a
    /// line over 64 KiB; binary; gone) is skipped and listed, and the others still change.
    func replaceAll(_ query: CodeQuery, with replacement: String, files: [String: CodeDiskStamp], in id: CodeProjectID,
                    openNow: @escaping @Sendable (String) async -> CodeOpenFile?) async throws -> CodeReplaceReport {
        guard let entry = live[id] else { throw CodeFailure.notOpen }
        var replaced: [String] = [], skipped: [String: CodeSkipReason] = [:]
        for path in files.keys.sorted() {
            if let tab = await openNow(path), tab.dirty || !tab.editable { skipped[path] = tab.editable ? .changed : .readOnly; continue }
            let now = Self.stamps([path], root: entry.root)[path]
            guard now == files[path] else { skipped[path] = now == nil ? .gone : .changed; continue }
            do { replaced += try entry.session.replaceAll(query, with: replacement, files: [path]).map(\.path) }
            catch { skipped[path] = CodeSkipReason.of(error) }
        }
        return CodeReplaceReport(replaced: replaced.sorted(), skipped: skipped.keys.sorted(), reasons: skipped)
    }

    /// Files modified less than this before a search started get no stamp: a coarse clock or a 1–2 s file system can
    /// round a write made during the search down to before it began.
    static let stampMargin: TimeInterval = 2

    /// Modification time and size of each path under `root` (the project's own files; read only).
    nonisolated private static func stamps(_ paths: Set<String>, root: URL) -> [String: CodeDiskStamp] {
        var out: [String: CodeDiskStamp] = [:]
        for path in paths {
            guard let values = try? root.appendingPathComponent(path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let modified = values.contentModificationDate, let size = values.fileSize else { continue }
            out[path] = CodeDiskStamp(modified: modified, size: UInt64(size))
        }
        return out
    }

    /// Moves `rel` to the project's trash (engine), closing its buffers. Callers ask first.
    func delete(_ rel: String, in id: CodeProjectID) throws { _ = try session(id).delete(rel) }

    /// Renames a project nobody holds (`CodeStore.renameProject`); a held one is refused.
    func renameProject(_ id: CodeProjectID, to name: String) throws {
        try closeUnheld(id)
        try store.renameProject(id, to: name)
    }

    /// Renames a project from its own workspace: the title now, a library project's folder once nobody holds it.
    func renameOpenProject(_ id: CodeProjectID, to name: String) throws {
        try store.renameOpenProject(id, to: name)
        settleName(id)
    }

    /// The project's title now; nil once it is forgotten.
    func title(_ id: CodeProjectID) -> String? { store.recent(id)?.title }

    /// The folder's waiting rename, unless a workspace holds the project or it has unsaved edits kept open.
    private func settleName(_ id: CodeProjectID) {
        guard store.recent(id)?.pendingName != nil, (try? closeUnheld(id)) != nil else { return }
        store.settleName(id)
    }

    /// Deletes a project nobody holds (`CodeStore.deleteProject`: its files are removed); a held one is refused.
    func deleteProject(_ id: CodeProjectID) throws {
        try closeUnheld(id, keepingBuffers: false)
        try store.deleteProject(id)
    }

    /// Forgets a recent; its folder stays. Refused (`.inUse`) while a workspace holds it; an unheld project still open
    /// (edits a close kept in the engine) is closed, and its recovery copies and trash go with its state.
    func forget(_ id: CodeProjectID) throws {
        try closeUnheld(id, keepingBuffers: false)
        try store.forget(id)
    }

    /// Whether Remove from recents would discard edits kept from an earlier close: buffers an unanswered close left
    /// open in the engine (nobody holds the project), or recovery copies. The library asks first when it would.
    func forgetDiscardsEdits(_ id: CodeProjectID) -> Bool {
        if let entry = live[id], entry.session.holders == 0, entry.session.hasOpenBuffers { return true }
        return !store.recoveries(in: id).isEmpty
    }

    // MARK: Recovery copies

    /// Where the recovery copy of `path` goes (app data, outside every project); the copy is recorded for the next open.
    func recoveryURL(for path: String, in id: CodeProjectID) throws -> URL {
        try store.recoveryURL(for: path, in: id)
    }

    /// The project's recovery copies, by project-relative path.
    func recoveries(in id: CodeProjectID) -> [String: URL] { store.recoveries(in: id) }

    nonisolated func removeRecovery(for path: String, in id: CodeProjectID) { store.removeRecovery(for: path, in: id) }

    /// An in-app delete: the copies at or under `path` go at once.
    nonisolated func removeRecoveries(under path: String, in id: CodeProjectID) { store.removeRecoveries(under: path, in: id) }

    /// An in-app rename or move: the copies follow at once.
    nonisolated func moveRecoveries(from: String, to: String, in id: CodeProjectID) {
        store.moveRecoveries(from: from, to: to, in: id)
    }

    /// The open project's folder on this device (`CodeProject.hostRoot`); nil when it isn't open.
    func root(_ id: CodeProjectID) -> URL? { live[id]?.root }

    /// Where the open project's folder will be once nobody holds it (a rename may be waiting): what another window opens.
    func nextRoot(_ id: CodeProjectID) -> URL? {
        guard let now = root(id), let name = store.recent(id)?.pendingName else { return root(id) }
        return now.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
    }

    /// The project's folder in Code's app data (beside `state.json`; `CodeStore.forget` removes it).
    nonisolated func appDataFolder(_ id: CodeProjectID) -> URL {
        store.appData.appendingPathComponent(id.raw.uuidString, isDirectory: true)
    }

    /// Releases the hold `open` took. The project stays open while unheld, until the idle limit closes it.
    func close(_ id: CodeProjectID) throws {
        live[id]?.session.release()
        settleName(id)
    }

    /// Closes every open project outright: SE_CLOSE_PROJECT drops unsaved buffers (tests, the app going away).
    func closeAll() {
        for id in Array(live.keys) { try? closeNow(id) }
    }

    /// Every open project's id (tests and diagnostics).
    var openProjects: [CodeProjectID] { Array(live.keys) }

    #if DEBUG
    private var seeded = false
    private var gitSeeded = false

    /// UI tests (`-codeGitSeed repo,<flags>` with `-codeTestFolder` and `-codeTestRemotes`): the Git tab's `repo`
    /// project, its origin a `file://` bare repository in the test remotes' folder (`CodeGitFixtures.seed`).
    private func seedGitForUITests() {
        guard !gitSeeded else { return }
        gitSeeded = true
        let flags = CodeGitFixtures.launchFlags
        guard !flags.isEmpty, let remotes = Self.engineFolders(appData: store.appData).testRemoteRoot else { return }
        try? CodeGitFixtures.seed(flags, store: store, testRemoteRoot: remotes,
                                  open: { id in try open(id).0 }, close: { id in try close(id) })
    }

    /// UI tests (`-codeTestSeed <name>` with `-codeTestFolder`): a library project `<name>` holding README.md, written
    /// through the engine and open in the project's one tab.
    private func seedForUITests() {
        guard !seeded, UserDefaults.standard.string(forKey: "codeTestFolder") != nil,
              let name = UserDefaults.standard.string(forKey: "codeTestSeed") else { return }
        seeded = true
        guard (try? store.recents())?.contains(where: { $0.title == name }) != true,
              let recent = try? store.create(name: name) else { return }
        do {
            let (session, _) = try open(recent.id)
            defer { try? close(recent.id) }
            try session.create("README.md", dir: false)
            let info = try session.open(path: "README.md")
            let caret = [CodeSel(caret: CodePos(line: 0, col: 0))]
            _ = try session.command(CodeCommandRequest(buffer: info.buffer, revision: info.revision, selections: caret,
                                                       command: .insert("# \(name)\n")))
            try session.save(buffer: info.buffer, force: false)
            try session.close(buffer: info.buffer)
            var tabs = [CodeTabState(path: "README.md", selections: caret, scrollLine: 0)]
            // The language-server tests (`-codeServerSeed YES`): a Python file, open and active. `-codeServerSeed nav`
            // (Phase 5 iOS-C: navigation, rename, actions, format): its own app.py and a second file, other.py.
            let serverSeed = UserDefaults.standard.string(forKey: "codeServerSeed")
            if serverSeed == "YES" || serverSeed == "nav" {
                var files = [("app.py", serverSeed == "nav" ? Self.navigationSeedText : Self.serverSeedText)]
                if serverSeed == "nav" { files.append(("other.py", "old = 1\nprint(old)\n")) }
                for (path, text) in files {
                    try session.create(path, dir: false)
                    let python = try session.open(path: path)
                    _ = try session.command(CodeCommandRequest(buffer: python.buffer, revision: python.revision, selections: caret,
                                                               command: .insert(text)))
                    try session.save(buffer: python.buffer, force: false)
                    try session.close(buffer: python.buffer)
                }
                tabs.append(CodeTabState(path: "app.py", selections: caret, scrollLine: 0))
            }
            try store.saveState(CodeProjectState(tabs: tabs, activeTab: tabs.count - 1), for: recent.id)
        } catch {}
    }

    /// `-codeServerSeed nav`'s app.py: a three-letter name at the start of the first line (the rename script renames
    /// from the caret to column 3), calls for references, and a line a formatter changes (`x=1`).
    static let navigationSeedText = """
    old = 1
    print(old)


    def print_value(value):
        print(value)


    def printer():
        print_value(old)
    x=1

    """

    /// `-codeServerSeed`'s app.py: definitions for the outline, words for word completion.
    static let serverSeedText = """
    class Shape:
        def area(self):
            return 0


    def print_value(value):
        print(value)


    def printer():
        print_value(1)

    """
    #endif

    // MARK: Plumbing

    private func session(_ id: CodeProjectID) throws -> CodeSession {
        guard let entry = live[id] else { throw CodeFailure.notOpen }
        return entry.session
    }

    private func closeNow(_ id: CodeProjectID) throws {
        guard let entry = live.removeValue(forKey: id) else { return }
        defer { entry.scoped?.stopAccessingSecurityScopedResource() }
        try entry.session.closeProject()
    }

    /// Closes a project no workspace holds; a held one is refused (`.inUse`). With `keepingBuffers` (rename), a project
    /// whose buffers are still open (edits a close kept in the engine) is refused too; deleting or forgetting it closes
    /// them, as the person asked for.
    private func closeUnheld(_ id: CodeProjectID, keepingBuffers: Bool = true) throws {
        guard let entry = live[id] else { return }
        if keepingBuffers {
            guard entry.session.closeIfIdle() else { throw CodeFailure.inUse }
        } else {
            guard entry.session.holders == 0 else { throw CodeFailure.inUse }
            try? entry.session.closeProject()
        }
        live[id] = nil
        entry.scoped?.stopAccessingSecurityScopedResource()
    }

    /// Past `maxIdleOpen`, closes the least recently used projects that no one holds and that have no open buffer.
    private func closeIdleProjects(keeping id: CodeProjectID) {
        var candidates = live.filter { $0.key != id }.sorted { $0.value.used < $1.value.used }.map(\.key)
        while live.count > Self.maxIdleOpen, !candidates.isEmpty {
            let oldest = candidates.removeFirst()
            guard let entry = live[oldest], entry.session.closeIfIdle() else { continue }
            live[oldest] = nil
            entry.scoped?.stopAccessingSecurityScopedResource()
        }
    }
}
