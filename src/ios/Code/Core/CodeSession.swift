import Foundation
import os

/// One open engine project. Every `se_call` for it runs under `lock`, so typing can call it synchronously from the
/// main actor while the coordinator's file work runs on its own executor; a call waits only for another call on the
/// same project. Only `CodeCoordinator` makes and closes sessions; the editor uses the buffer methods. Android twin:
/// code/core/CodeSession.kt.
/// A job's start answer (`{"job":n}`).
struct CodeJobStarted: Decodable { let job: UInt64 }

final class CodeSession: @unchecked Sendable {
    private struct State {
        var project: UInt64
        var buffers: Set<UInt64> = []
        var scopes: [String] = []
        /// Callers holding the session (`CodeCoordinator.open` takes a hold, `close` releases it).
        var holds = 0
        /// Buffers the editor opened (`open(path:)`) and hasn't closed: the agent never closes these.
        var editorBuffers: Set<UInt64> = []
        /// The agent's temporary opens (`openForAgent`), by buffer.
        var agentHolds: [UInt64: Int] = [:]
        /// When the person last changed each buffer (typing, their undo and redo, a project replace).
        var userChanged: [UInt64: ContinuousClock.Instant] = [:]
    }

    let id: CodeProjectID
    private let lock: OSAllocatedUnfairLock<State>

    init(id: CodeProjectID, project: UInt64) {
        self.id = id
        lock = OSAllocatedUnfairLock(initialState: State(project: project))
    }

    /// The scope names `CodeSpan.scope` indexes (sent with the project's first `lines`, append-only).
    var scopes: [String] { lock.withLockUnchecked { $0.scopes } }

    /// Whether the session has any buffer open; the coordinator closes only idle projects on its own.
    var hasOpenBuffers: Bool { lock.withLockUnchecked { !$0.buffers.isEmpty } }

    var isOpen: Bool { lock.withLockUnchecked { $0.project != 0 } }

    /// How many callers hold the session.
    var holders: Int { lock.withLockUnchecked { $0.holds } }

    func hold() { lock.withLockUnchecked { $0.holds += 1 } }

    func release() { lock.withLockUnchecked { $0.holds = max(0, $0.holds - 1) } }

    /// Closes the project only when no caller holds it and no buffer is open, checked and closed as one step under the
    /// lock, so nothing can open a buffer or take a hold in between. True when it closed (or was closed already).
    func closeIfIdle() -> Bool {
        lock.withLockUnchecked { state in
            guard state.project != 0 else { return true }
            guard state.holds == 0, state.buffers.isEmpty else { return false }
            let project = state.project
            state.project = 0
            _ = try? CodeNative.run(.closeProject, project: project)
            return true
        }
    }

    // MARK: Buffers

    /// SE_OPEN_FILE. The file is read outside the session's lock (the engine reads it without the project lock too), so
    /// call it off the main thread; typing on the main thread never waits for it. Two opens of one file give one buffer.
    func open(path: String) throws -> CodeBufferInfo {
        let info = try unlocked(.openFile, ["path": path]).decode(CodeBufferInfo.self)
        try lock.withLockUnchecked { state in
            // A project closed during the read: its buffers went with it.
            guard state.project != 0 else { throw CodeFailure.notOpen }
            state.buffers.insert(info.buffer)
            state.editorBuffers.insert(info.buffer)
        }
        return info
    }

    /// SE_OPEN_FILE for Senko's tools (off the main thread, as `open(path:)`): the same buffer the editor has for the
    /// file, if it has one, held until `releaseAgent`.
    func openForAgent(path: String) throws -> CodeBufferInfo {
        let info = try unlocked(.openFile, ["path": path]).decode(CodeBufferInfo.self)
        try lock.withLockUnchecked { state in
            guard state.project != 0 else { throw CodeFailure.notOpen }
            state.buffers.insert(info.buffer)
            state.agentHolds[info.buffer, default: 0] += 1
        }
        return info
    }

    /// Lets go of an `openForAgent` buffer: it closes only when the agent holds it no more and the editor never opened it
    /// (decided under the lock, so an editor open racing this one keeps its buffer). Buffer ids are shared with the
    /// editor, so the agent never closes a buffer a tab has.
    func releaseAgent(buffer: UInt64) {
        lock.withLockUnchecked { state in
            guard let count = state.agentHolds[buffer] else { return }
            if count > 1 { state.agentHolds[buffer] = count - 1; return }
            state.agentHolds[buffer] = nil
            guard state.project != 0, !state.editorBuffers.contains(buffer), state.buffers.contains(buffer) else { return }
            _ = try? CodeNative.run(.closeFile, project: state.project, json: CodeNative.encode(["buffer": buffer]))
            state.buffers.remove(buffer)
            state.userChanged[buffer] = nil
        }
    }

    /// Whether the editor has `buffer` open (a tab, or edits a close kept in the engine).
    func editorHolds(buffer: UInt64) -> Bool { lock.withLockUnchecked { $0.editorBuffers.contains(buffer) } }

    /// When the person last changed `buffer` (a command, their undo or redo, a project replace), nil if never since it
    /// opened. Senko's edits don't count.
    func lastUserCommand(buffer: UInt64) -> ContinuousClock.Instant? {
        lock.withLockUnchecked { $0.userChanged[buffer] }
    }

    /// The buffer's whole text, lines joined by "\n" (no cut lines), read in pages of 2,000 lines.
    func wholeText(buffer: UInt64) throws -> String {
        let count = try info(buffer: buffer).lineCount
        var lines: [String] = []
        lines.reserveCapacity(Int(count))
        var first: UInt32 = 0
        while first < max(count, 1) {
            let page = try self.lines(buffer: buffer, first: first, count: min(2_000, max(count, 1) - first), maxCols: nil, budgetMs: 0)
            if page.lines.isEmpty { break }
            lines += page.lines.map(\.text)
            first += UInt32(page.lines.count)
        }
        return lines.joined(separator: "\n")
    }

    func info(buffer: UInt64) throws -> CodeBufferInfo {
        try call(.info, ["buffer": buffer]).decode(CodeBufferInfo.self)
    }

    /// The column a line is cut at for drawing: longer lines come back cut (`CodeStyledLine.length`).
    static let maxDrawnColumns: UInt32 = 10_000

    /// SE_LINES (at most 2,000 lines), each line longer than `maxCols` cut there; at most `budgetMs` of parsing runs.
    /// `styled` false: the parse of this revision is still running, so the lines are plain (ask again later).
    func lines(buffer: UInt64, first: UInt32, count: UInt32, maxCols: UInt32? = CodeSession.maxDrawnColumns,
               budgetMs: UInt32? = nil) throws -> CodeLinesAnswer {
        struct Request: Encodable { let buffer: UInt64; let first: UInt32; let count: UInt32; let maxCols: UInt32?; let budgetMs: UInt32? }
        return try locked { state in
            let answer = try CodeNative.run(.lines, project: state.project,
                                            json: CodeNative.encode(Request(buffer: buffer, first: first, count: count,
                                                                            maxCols: maxCols, budgetMs: budgetMs)))
                .decode(CodeLinesAnswer.self)
            if let scopes = answer.scopes, scopes.count >= state.scopes.count { state.scopes = scopes }
            return answer
        }
    }

    /// SE_COMMAND; the request's own revision is the one checked.
    func command(_ request: CodeCommandRequest) throws -> CodeCommandResult {
        try locked { state in
            let result = try CodeNative.run(.command, project: state.project, json: CodeNative.encode(request)).decode(CodeCommandResult.self)
            state.userChanged[request.buffer] = .now
            return result
        }
    }

    /// SE_EDIT: `edits` (ordered, not overlapping) at `revision` (the buffer's current one, else `.stale` and nothing
    /// changes), as one undo step. Holds the project lock for the call: call it on the main actor, with the typing.
    func edit(buffer: UInt64, revision: UInt64, edits: [CodeTextEdit], origin: CodeOrigin) throws -> CodeCommandResult {
        struct Request: Encodable { let buffer: UInt64; let edits: [CodeTextEdit]; let origin: CodeOrigin }
        return try locked { state in
            let result = try CodeNative.run(.edit, project: state.project, revision: revision,
                                            json: CodeNative.encode(Request(buffer: buffer, edits: edits, origin: origin)))
                .decode(CodeCommandResult.self)
            if origin == .user { state.userChanged[buffer] = .now }
            return result
        }
    }

    /// SE_TEXT_DIFF (no project lock, any thread).
    func textDiff(old: String, new: String, context: Int = 3) throws -> CodeTextDiff {
        struct Request: Encodable { let old: String; let new: String; let context: Int }
        return try CodeNative.run(.textDiff, json: CodeNative.encode(Request(old: old, new: new, context: context)))
            .decode(CodeTextDiff.self)
    }

    /// SE_CLASSIFY_COMMAND for a command that runs in the project root: script files it runs are read from the project.
    /// Outside the session's lock (the engine never takes the project lock for it); call it off the main thread.
    func classify(_ command: String) throws -> [CodeRisk] {
        struct Answer: Decodable { let risks: [CodeRisk] }
        return try unlocked(.classifyCommand, ["command": command]).decode(Answer.self).risks
    }

    /// Undoes one step at `revision` (the buffer's current one, else `.stale`): the new revision, one caret at the end
    /// of what the step changed, and the lines it changed.
    /// `user`: the person's own undo (the editor's), which counts as typing for `lastUserCommand`.
    func undo(buffer: UInt64, revision: UInt64, user: Bool = false) throws -> CodeCommandResult {
        try history(.undo, buffer: buffer, revision: revision, user: user)
    }

    func redo(buffer: UInt64, revision: UInt64, user: Bool = false) throws -> CodeCommandResult {
        try history(.redo, buffer: buffer, revision: revision, user: user)
    }

    private func history(_ action: CodeAction, buffer: UInt64, revision: UInt64, user: Bool) throws -> CodeCommandResult {
        try locked { state in
            let result = try CodeNative.run(action, project: state.project, revision: revision,
                                            json: CodeNative.encode(["buffer": buffer])).decode(CodeCommandResult.self)
            if user { state.userChanged[buffer] = .now }
            return result
        }
    }

    /// Writes the buffer to its file, outside the session's lock (call it off the main thread). `.diskChanged` when the
    /// file changed on disk since it was read, unless `force`. A failed save leaves the buffer dirty. An edit made
    /// during the write is kept and not marked saved (`CodeSaveResult.dirty`).
    @discardableResult
    func save(buffer: UInt64, force: Bool) throws -> CodeSaveResult {
        struct Request: Encodable { let buffer: UInt64; let force: Bool }
        return try unlocked(.save, Request(buffer: buffer, force: force)).decode(CodeSaveResult.self)
    }

    /// SE_SAVE_COPY: the buffer's current text, UTF-8, written to `path` (absolute, outside every open project), for a
    /// recovery copy of edits that can't be saved. The buffer is unchanged. Outside the session's lock.
    func saveCopy(buffer: UInt64, to path: URL) throws {
        struct Request: Encodable { let buffer: UInt64; let path: String }
        _ = try unlocked(.saveCopy, Request(buffer: buffer, path: path.path))
    }

    /// Closes the buffer; unsaved changes are dropped.
    func close(buffer: UInt64) throws {
        try locked { state in
            _ = try CodeNative.run(.closeFile, project: state.project, json: CodeNative.encode(["buffer": buffer]))
            state.buffers.remove(buffer)
            state.editorBuffers.remove(buffer)
            state.userChanged[buffer] = nil
        }
    }

    // MARK: Files (the coordinator's)

    func listDir(_ rel: String) throws -> [CodeEntry] {
        try call(.listDir, ["path": rel]).decode([CodeEntry].self)
    }

    /// SE_RESCAN; the folders are read outside the session's lock (call it off the main thread).
    func rescan(dirs: [String]) throws -> [CodeChange] {
        try unlocked(.rescan, ["dirs": dirs]).decode([CodeChange].self)
    }

    func create(_ rel: String, dir: Bool) throws {
        struct Request: Encodable { let path: String; let dir: Bool }
        try locked { state in
            _ = try CodeNative.run(.create, project: state.project, json: CodeNative.encode(Request(path: rel, dir: dir)))
        }
    }

    func rename(_ from: String, to: String) throws {
        _ = try call(.rename, ["from": from, "to": to])
    }

    /// Moves `rel` to the project's trash; returns the buffers that closed with it.
    func delete(_ rel: String) throws -> [UInt64] {
        struct Answer: Decodable { let closed: [UInt64] }
        return try locked { state in
            let closed = try CodeNative.run(.delete, project: state.project, json: CodeNative.encode(["path": rel]))
                .decode(Answer.self).closed
            state.buffers.subtract(closed)
            state.editorBuffers.subtract(closed)
            for buffer in closed { state.agentHolds[buffer] = nil; state.userChanged[buffer] = nil }
            return closed
        }
    }

    /// SE_FIND_FILES: files whose path holds `query`'s characters in order, best first, at most `limit` (1 to 200).
    /// The engine walks the project without its locks, and so does this: the call runs outside the session's lock, so
    /// typing on the main actor never waits for it (a project closed meanwhile answers `.notOpen`).
    func findFiles(_ query: String, limit: Int) throws -> [CodeFileHit] {
        struct Request: Encodable { let query: String; let limit: Int }
        let project = lock.withLockUnchecked { $0.project }
        guard project != 0 else { throw CodeFailure.notOpen }
        return try CodeNative.run(.findFiles, project: project, json: CodeNative.encode(Request(query: query, limit: limit)))
            .decode([CodeFileHit].self)
    }

    // MARK: Find and search

    /// SE_FIND: `query` in the buffer's live text (saved or not), at most 10 000 matches; with `replacement`, each
    /// match carries what a replace would put there. `revision` is the revision the matches are for (drop the answer
    /// when the buffer has moved on). The text is searched outside the session's lock (call it off the main thread).
    func find(buffer: UInt64, query: CodeQuery, replacement: String?) throws -> (matches: [CodeFindMatch], truncated: Bool, revision: UInt64) {
        struct Request: Encodable { let buffer: UInt64; let query: CodeQuery; let replacement: String? }
        struct Answer: Decodable { let matches: [CodeFindMatch]; let truncated: Bool }
        let output = try unlocked(.find, Request(buffer: buffer, query: query, replacement: replacement))
        let answer = try output.decode(Answer.self)
        return (answer.matches, answer.truncated, output.revision)
    }

    // MARK: Streaming search

    /// SE_SEARCH_START: the project search as a job on the engine's own thread; the id is polled. Bad input fails here.
    func searchStart(_ query: CodeQuery, replacement: String?) throws -> UInt64 {
        struct Request: Encodable { let query: CodeQuery; let replacement: String? }
        struct Answer: Decodable { let search: UInt64 }
        return try unlocked(.searchStart, Request(query: query, replacement: replacement)).decode(Answer.self).search
    }

    /// SE_SEARCH_POLL: the matches found since the last poll (never waits). `done` comes with the last ones.
    func searchPoll(_ search: UInt64, max: Int = 500) throws -> (matches: [CodeSearchMatch], done: Bool, truncated: Bool, skipped: Int) {
        struct Request: Encodable { let search: UInt64; let max: Int }
        struct Answer: Decodable { let matches: [CodeSearchMatch]; let done: Bool; let truncated: Bool; let skipped: Int? }
        let answer = try unlocked(.searchPoll, Request(search: search, max: max)).decode(Answer.self)
        return (answer.matches, answer.done, answer.truncated, answer.skipped ?? 0)
    }

    /// SE_SEARCH_STOP: stops and forgets the job (one already gone is fine).
    func searchStop(_ search: UInt64) {
        _ = try? unlocked(.searchStop, ["search": search])
    }

    /// SE_REPLACE_ALL over `files`: open ones change as one unsaved undo step each, closed ones are rewritten on disk.
    /// Only files that changed come back.
    func replaceAll(_ query: CodeQuery, with replacement: String, files: [String]) throws -> [CodeReplaced] {
        struct Request: Encodable { let query: CodeQuery; let replacement: String; let files: [String] }
        return try locked { state in
            let changed = try CodeNative.run(.replaceAll, project: state.project,
                                             json: CodeNative.encode(Request(query: query, replacement: replacement, files: files)))
                .decode([CodeReplaced].self)
            // The person's replace changed their open files, as typing does.
            for buffer in changed.compactMap(\.buffer) { state.userChanged[buffer] = .now }
            return changed
        }
    }

    /// SE_CLOSE_PROJECT. Later calls throw `.notOpen`.
    func closeProject() throws {
        try lock.withLockUnchecked { state in
            guard state.project != 0 else { return }
            let project = state.project
            state.project = 0
            state.buffers = []
            state.editorBuffers = []
            state.agentHolds = [:]
            state.userChanged = [:]
            _ = try CodeNative.run(.closeProject, project: project)
        }
    }

    // MARK: Git (Phase 4 Task 5)

    /// A git action (SE_GIT_*) outside this session's lock, like `classify`: the engine takes its own project lock for
    /// the ones that change files (checkout, stash, resolve, abort), so typing never waits here. Call it off the main
    /// thread (`CodeGitClient` does).
    func git<T: Encodable>(_ action: CodeAction, _ request: T) throws -> CodeOutput {
        let project = lock.withLockUnchecked { $0.project }
        guard project != 0 else { throw CodeFailure.notOpen }
        // Git codes are read only here (`fromGit`): "stale" from any other action is the buffer revision's.
        do { return try CodeNative.call(action, project: project, json: CodeNative.encode(request)) }
        catch let error as CodeNative.BridgeError { throw CodeFailure.fromGit(error) }
    }

    /// A network git action (SE_GIT_FETCH, SE_GIT_PULL, SE_GIT_PUSH): the request is checked and the job started; its
    /// id comes back (follow it with `CodeJobStream`).
    func gitJob<T: Encodable>(_ action: CodeAction, _ request: T) throws -> UInt64 {
        try git(action, request).decode(CodeJobStarted.self).job
    }

    // MARK: Run (Phase 4 Task 9)

    /// A run action (SE_RUN_REMOTE, SE_RUN_SUGGEST) outside this session's lock, like `git`: neither takes the engine's
    /// project lock. A refusal comes back as the bridge's error unchanged, so only the Run tab reads its codes (never
    /// the shared `CodeFailure.from`). Call it off the main thread.
    func run<T: Encodable>(_ action: CodeAction, _ request: T) throws -> CodeOutput {
        let project = lock.withLockUnchecked { $0.project }
        guard project != 0 else { throw CodeFailure.notOpen }
        return try CodeNative.call(action, project: project, json: CodeNative.encode(request))
    }

    // MARK: Language servers (Phase 5)

    /// A language-server or no-server action (SE_LSP_*, SE_WORD_COMPLETE, SE_OUTLINE) outside this session's lock, like
    /// `run`: none takes the engine's project lock for long (senko_code.h, "Threads"), and SE_LSP_WAIT holds none while it
    /// waits, so typing never waits here. A refusal comes back as the bridge's error unchanged (only the language service
    /// reads its codes). Never on the main thread: plan, start, sync-and-restart and peek connect to a machine, and the
    /// wait blocks. `CodeLanguageService` is the only caller.
    func lsp(_ action: CodeAction, json: Data) throws -> CodeOutput {
        let project = lock.withLockUnchecked { $0.project }
        guard project != 0 else { throw CodeNative.BridgeError(status: CodeNative.Status.handle, message: "closed") }
        return try CodeNative.call(action, project: project, json: json)
    }

    // MARK: Plumbing

    private func locked<T>(_ body: (inout State) throws -> T) throws -> T {
        try lock.withLockUnchecked { state in
            guard state.project != 0 else { throw CodeFailure.notOpen }
            return try body(&state)
        }
    }

    /// A call that does its slow part with the engine's project lock free (senko_code.h, "Threads"): it runs outside
    /// this session's lock too, so typing on the main thread never waits for it.
    private func unlocked<T: Encodable>(_ action: CodeAction, _ request: T, revision: UInt64 = 0) throws -> CodeOutput {
        let project = lock.withLockUnchecked { $0.project }
        guard project != 0 else { throw CodeFailure.notOpen }
        return try CodeNative.run(action, project: project, revision: revision, json: CodeNative.encode(request))
    }

    private func call<T: Encodable>(_ action: CodeAction, _ request: T, revision: UInt64 = 0) throws -> CodeOutput {
        try locked { state in
            try CodeNative.run(action, project: state.project, revision: revision, json: CodeNative.encode(request))
        }
    }
}
