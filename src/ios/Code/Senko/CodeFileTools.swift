import Foundation

/// Code's `file_read`, `file_write`, `file_edit`, `file_search` and `file_delete`, through the project's engine session.
/// Reads see the live buffer (unsaved editor text included). A change is one `SE_EDIT` with origin `senko` (one undo step
/// of its own) at the revision just read, then a save; the tab holding the buffer follows through the workspace's hooks
/// (`engineEdited`, `engineSaved`, `engineCreated`, `deleteEntryOrThrow`). The agent opens buffers with
/// `openForAgent`/`releaseAgent`, so it never closes one a tab holds. Outputs and failures are English (the model reads
/// them), failures starting with their code. Android twin: code/senko/CodeFileTools.kt.
@MainActor
struct CodeFileTools {
    let tools: CodeAgentTools
    let host: CodeEditorHost

    private var session: CodeSession { host.session }
    private var workspace: CodeWorkspaceModel? { host.workspace }

    /// `file_read`'s character budget when the model gives none (the built-in tool's default).
    static let defaultReadLength = 15_000
    static let defaultSearchResults = 200
    static let maxSearchResults = 2_000

    private func fail(_ code: String, _ message: String) -> EditorHostToolResult { CodeAgentTools.fail(code, message) }
    private func done(_ text: String) -> EditorHostToolResult { EditorHostToolResult(text: text, success: true, imagePNG: nil) }

    // l10n-ok: everything this type answers is model-only text.

    // MARK: Paths

    private func outside(_ raw: String) -> EditorHostToolResult {
        let root = tools.project?.guestRoot.map { ", or absolute under \($0)" } ?? ""
        return fail("outside_project", "\(raw) is outside the project. Use a path relative to the project root\(root).")
    }

    /// The project-relative path of `args.path`, or the failure to answer.
    private func path(_ args: ToolArguments, allowRoot: Bool = false) -> Result<String, Failure> {
        guard let raw = args.string("path") ?? args.string("file_path"), !raw.isEmpty else {
            return .failure(Failure(fail("invalid_args", "path is missing.")))
        }
        guard let rel = tools.relative(raw) else { return .failure(Failure(outside(raw))) }
        if rel.isEmpty, !allowRoot { return .failure(Failure(fail("invalid_args", "\(raw) is the project folder, not a file."))) }
        // A link inside the project that leads out of it: refused here, and again by the engine.
        guard !leavesProject(rel) else { return .failure(Failure(outside(raw))) }
        return .success(rel)
    }

    struct Failure: Error {
        let result: EditorHostToolResult
        init(_ result: EditorHostToolResult) { self.result = result }
    }

    private var hostRoot: URL { host.project.hostRoot }

    private func hostURL(_ rel: String) -> URL { rel.isEmpty ? hostRoot : hostRoot.appendingPathComponent(rel) }

    /// Where the deepest existing part of `rel` really is (links resolved), relative to the root resolved the same way;
    /// nil when that is outside the project.
    private func resolvedRelative(_ rel: String) -> String? {
        var probe = hostURL(rel)
        while probe.path.count > hostRoot.path.count, !FileManager.default.fileExists(atPath: probe.path),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: probe.path)) == nil {
            probe.deleteLastPathComponent()
        }
        let root = hostRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let real = probe.resolvingSymlinksInPath().standardizedFileURL.path
        if real == root { return "" }
        return real.hasPrefix(root + "/") ? String(real.dropFirst(root.count + 1)) : nil
    }

    /// `rel` goes out of the project through a link (to a folder or file outside it, or a dangling one).
    func leavesProject(_ rel: String) -> Bool {
        var probe = hostURL(rel)
        // A dangling link anywhere on the way: refused (it could be made to point anywhere).
        while probe.path.count > hostRoot.path.count {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: probe.path)) != nil,
               !FileManager.default.fileExists(atPath: probe.path) { return true }
            probe.deleteLastPathComponent()
        }
        return resolvedRelative(rel) == nil
    }

    /// Whether `rel` is in a `.git` folder (or is one), by name, or through a link inside the project that leads there:
    /// hooks and config written there would run under commands that don't ask.
    func isGitInternal(_ rel: String) -> Bool {
        let isGit = { (path: String) in path.split(separator: "/").contains { $0.lowercased() == ".git" } }
        if isGit(rel) { return true }
        // The deepest part of the path that exists, with its links resolved.
        return resolvedRelative(rel).map(isGit) ?? false
    }

    private func gitRefusal(_ rel: String) -> EditorHostToolResult {
        fail("git_internal", "\(rel) is inside .git/. Senko's file tools don't change git's own files; use git commands.")
    }

    private enum Existing { case none, file, folder }

    private func existing(_ rel: String) -> Existing {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: hostURL(rel).path, isDirectory: &isDir) else { return .none }
        return isDir.boolValue ? .folder : .file
    }

    // MARK: Engine errors

    private func engineFailure(_ error: Error, _ rel: String) -> EditorHostToolResult {
        switch error {
        case CodeFailure.invalidPath: return outside(rel)
        case CodeFailure.readOnly: return fail("read_only", "\(rel) is read-only in the editor (too large, or a very long line).")
        case CodeFailure.binary: return fail("binary", "\(rel) is a binary file.")
        case CodeFailure.limit: return fail("limit", "the change is too large (a line over 64 KiB, or over 8 MiB of text). Split it up.")
        case CodeFailure.diskChanged: return fail("disk_changed", "\(rel) changed on disk since it was read. Read it again.")
        case CodeFailure.notOpen: return fail("file_changed_retry", "\(rel) was closed while Senko worked on it. Read it again.")
        case CodeFailure.busy: return fail("file_changed_retry", "\(rel) is being saved. Try again.")
        case CodeFailure.nameTaken: return fail("invalid_args", "\(rel) already exists.")
        case let bridge as CodeNative.BridgeError:
            return fail("invalid_args", "the editor refused this (\(bridge.code.isEmpty ? "status \(bridge.status)" : bridge.code)).")
        default: return fail("invalid_args", "the editor refused this (\(String(describing: error))).")
        }
    }

    // MARK: Buffers

    /// Opens `rel` for the agent off the main thread (the same buffer a tab has, if one does).
    private func openBuffer(_ rel: String) async -> Result<CodeBufferInfo, Failure> {
        let session = self.session
        switch await CodeWorkspaceModel.offMain({ try session.openForAgent(path: rel) }) {
        case .success(let info): return .success(info)
        case .failure(let error): return .failure(Failure(engineFailure(error, rel)))
        }
    }

    /// Saves a buffer Senko changed and lets the tab know. A file changed on disk meanwhile: Senko's change is taken back
    /// (when nothing came after it), the folders are read again, and the answer says to read the file again.
    #if DEBUG
    /// Tests: runs on the main actor just before Senko's save starts (the person typing while it is written).
    static var beforeSaveForTests: (@MainActor (UInt64) async -> Void)?
    #endif

    private func save(_ buffer: UInt64, rel: String, after result: CodeCommandResult) async -> EditorHostToolResult? {
        #if DEBUG
        await Self.beforeSaveForTests?(buffer)
        #endif
        let session = self.session
        switch await CodeWorkspaceModel.offMain({ try session.save(buffer: buffer, force: false) }) {
        case .success(let saved):
            workspace?.engineSaved(buffer: buffer, saved)
            return nil
        case .failure(CodeFailure.diskChanged):
            var undone = false
            if let back = try? session.undo(buffer: buffer, revision: result.revision) {
                workspace?.engineEdited(buffer: buffer, back)
                undone = true
            }
            _ = await tools.rescan()
            return fail("disk_changed", "\(rel) changed on disk since it was read, so " + (undone
                ? "nothing was written. Read it again."
                : "the change is in the editor but not saved. Read it again."))
        case .failure(let error):
            return fail("save_failed", "the change is in the editor but couldn't be saved (\(String(describing: type(of: error)))). It is saved again later.")
        }
    }

    // MARK: file_read

    func read(_ args: ToolArguments) async -> EditorHostToolResult {
        let rel: String
        switch path(args) { case .success(let p): rel = p; case .failure(let f): return f.result }
        switch existing(rel) {
        case .none: return fail("not_found", "\(rel) doesn't exist.")
        case .folder: return fail("invalid_args", "\(rel) is a folder. Use file_search, or shell_execute ls.")
        case .file: break
        }
        let opened: CodeBufferInfo
        switch await openBuffer(rel) { case .success(let i): opened = i; case .failure(let f): return f.result }
        defer { session.releaseAgent(buffer: opened.buffer) }
        do {
            let info = try session.info(buffer: opened.buffer)
            if info.kind == .binary { return binaryPreview(rel, revision: tools.token(path: rel, text: "")) }
            let text = try session.wholeText(buffer: info.buffer)
            let offset = max(1, args.int("offset") ?? 1)
            let lines = args.int("lines").map { max(1, $0) }
            let limit = max(1, min(FileReadWindow.characterCeiling, args.int("max_length") ?? Self.defaultReadLength))
            let window = FileReadWindow.make(text, offset: offset, lineLimit: lines, maxLength: limit,
                                             fromEnd: args.string("direction") == "tail")
            var header = window.header(path: rel, bytes: text.utf8.count)
            header.removeLast()
            header += " | revision=\(tools.token(path: rel, text: text)) | kind=\(Self.kindName(info.kind))]"
            return done(header + "\n" + window.text)
        } catch {
            return engineFailure(error, rel)
        }
    }

    static func kindName(_ kind: CodeFileKind) -> String {
        switch kind {
        case .text: "text"
        case .readOnly: "read-only"
        case .binary: "binary"
        }
    }

    /// Today's hex preview of a binary file (its first 64 bytes, from disk).
    private func binaryPreview(_ rel: String, revision: UInt64) -> EditorHostToolResult {
        let url = hostURL(rel)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let head = (try? FileHandle(forReadingFrom: url)).flatMap { handle -> Data? in
            defer { try? handle.close() }
            return try? handle.read(upToCount: 64)
        } ?? Data()
        return done("[\(rel) | \(size) bytes | binary file | revision=\(revision) | kind=binary]\nHex preview: "
                    + head.map { String(format: "%02x", $0) }.joined(separator: " "))
    }

    // MARK: file_edit

    func edit(_ args: ToolArguments, cardID: String) async -> EditorHostToolResult {
        let rel: String
        switch path(args) { case .success(let p): rel = p; case .failure(let f): return f.result }
        guard let old = args.string("old_string"), let replacement = args.string("new_string") else {
            return fail("invalid_args", "old_string and new_string are required.")
        }
        guard !old.isEmpty else { return fail("invalid_args", "old_string must not be empty. Use file_write to create or replace a file.") }
        guard !isGitInternal(rel) else { return gitRefusal(rel) }
        switch existing(rel) {
        case .none: return fail("not_found", "\(rel) doesn't exist. Use file_write to create it.")
        case .folder: return fail("invalid_args", "\(rel) is a folder.")
        case .file: break
        }
        let all = args.bool("replace_all") ?? false
        let wanted = args.int("revision").map(UInt64.init)
        let opened: CodeBufferInfo
        switch await openBuffer(rel) { case .success(let i): opened = i; case .failure(let f): return f.result }
        defer { session.releaseAgent(buffer: opened.buffer) }
        let buffer = opened.buffer
        do {
            // The pending rule first, then the revision and text it is worked out on, then the write at that revision:
            // typing in between makes the engine refuse it as stale, and it waits as a suggestion (never retried over the
            // typing).
            let waits = await pending.shouldWait(path: rel)
            let info = try session.info(buffer: buffer)
            if let refusal = refusal(for: info, rel: rel) { return refusal }
            let text = try session.wholeText(buffer: buffer)
            let ranges: [Range<String.Index>], fuzzy: Bool
            switch FileEditMatcher.locate(old, in: text) {
            case .exact(let found): ranges = found; fuzzy = false
            case .folded(let found): ranges = found; fuzzy = true
            case .missing(let hint):
                return fail("not_found", "old_string not found in \(rel). Use file_read to see the file as it is now.\n\n" + hint)
            }
            guard ranges.count == 1 || all else {
                return fail("invalid_args", "old_string matches \(ranges.count) places in \(rel). Give more surrounding context to make it unique, or set replace_all.")
            }
            let index = CodeTextPositions(text)
            let edits = ranges.map { CodeTextEdit(start: index.position($0.lowerBound), end: index.position($0.upperBound), text: replacement) }
            let suggestion = { (base: CodeBufferInfo) in
                CodePendingSuggestions.Pending(id: UUID().uuidString, path: rel, cardID: cardID, baseRevision: base.revision,
                                               oldString: old, newString: replacement, wholeText: nil, replaceAll: all,
                                               baseDigest: CodeAgentTools.hex(CodeAgentTools.digest(text)))
            }
            if waits { return await suggest(suggestion(info), rel: rel, text: text, proposed: CodeTextEdits.apply(edits, to: text)) }
            if let wanted, !tools.isCurrent(wanted, path: rel, text: text) { return stale(rel, text: text) }
            #if DEBUG
            await Self.beforeApplyForTests?(buffer)
            #endif
            let result: CodeCommandResult
            do {
                result = try session.edit(buffer: buffer, revision: info.revision, edits: edits, origin: .senko)
                // Before anything else can run on this actor: lsp_diagnostics waits for its server's report on this
                // revision (a report processed during the awaits below would otherwise be missed).
                workspace?.language?.senkoEdited(path: rel, language: opened.language, revision: result.revision)
            } catch CodeFailure.stale {
                // The person typed after the check: the edit waits for them; what they typed stays.
                let now = (try? session.wholeText(buffer: buffer)) ?? text
                return await suggest(suggestion(info), rel: rel, text: now,
                                     proposed: Self.matched(old, replacement, all: all, in: now) ?? now)
            }
            // The token is for the text Senko made, read now, before the save lets typing in: anything the person
            // types meanwhile makes the next write stale.
            let after = (try? session.wholeText(buffer: buffer)) ?? ""
            let token = tools.token(path: rel, text: after)
            workspace?.engineEdited(buffer: buffer, result)
            if let failure = await save(buffer, rel: rel, after: result) { return failure }
            await record(cardID, rel: rel, before: text, after: after, revision: result.revision, buffer: buffer)
            return done("Edited \(rel) (\(ranges.count) replacement\(ranges.count == 1 ? "" : "s")) | revision=\(token)"
                        + (fuzzy ? " — fuzzy-matched: quotes/whitespace normalized" : ""))
        } catch {
            return engineFailure(error, rel)
        }
    }

    #if DEBUG
    /// Tests: runs on the main actor between Senko's check of the file and its write (the person typing then).
    static var beforeApplyForTests: (@MainActor (UInt64) async -> Void)?
    #endif

    private var pending: CodePendingSuggestions { host.pending }

    /// `text` with `old` replaced by `new` (every match with `all`, else the one match), or nil when that isn't there.
    static func matched(_ old: String, _ new: String, all: Bool, in text: String) -> String? {
        let ranges: [Range<String.Index>]
        switch FileEditMatcher.locate(old, in: text) {
        case .exact(let found), .folded(let found): ranges = found
        case .missing: return nil
        }
        guard ranges.count == 1 || all else { return nil }
        let index = CodeTextPositions(text)
        return CodeTextEdits.apply(ranges.map { CodeTextEdit(start: index.position($0.lowerBound), end: index.position($0.upperBound), text: new) }, to: text)
    }

    /// Keeps `suggestion` waiting, with its card (the change it would make to `text`), and answers the model.
    private func suggest(_ suggestion: CodePendingSuggestions.Pending, rel: String, text: String, proposed: String) async -> EditorHostToolResult {
        let diff = await Self.diff(text, proposed, session: session)
        host.pending.add(suggestion)
        host.cards.update(suggestion.cardID, sessionID: host.chatSessionID) {
            $0.diff = CodeDiffCard(path: rel, diff: diff, revisionAfter: nil, state: .pending, pendingID: suggestion.id)
        }
        return done("pending_suggestion: The user is editing \(rel). Your change is waiting for them to accept or reject; don't repeat it.")
    }

    /// The engine's diff of the host's own before and after text, off the main thread; a cut-short one when it fails.
    static func diff(_ before: String, _ after: String, session: CodeSession) async -> CodeTextDiff {
        await Task.detached(priority: .userInitiated) { try? session.textDiff(old: before, new: after) }.value
            ?? CodeTextDiff(hunks: [], added: 0, removed: 0, truncated: true)
    }

    /// The diff card of an edit Senko made, and what its Undo needs while the buffer stays as Senko left it.
    private func record(_ cardID: String, rel: String, before: String, after: String, revision: UInt64, buffer: UInt64) async {
        let diff = await Self.diff(before, after, session: session)
        let card = CodeDiffCard(path: rel, diff: diff, revisionAfter: revision, state: .applied)
        host.landed(cardID, card: card, live: CodeCardStore.LiveEdit(session: ObjectIdentifier(session), buffer: buffer,
                                                                         afterDigest: CodeAgentTools.digest(after)))
    }

    /// Applies a waiting suggestion to the file as it is now (Accept): its diff card, accepted, or nil (out of date:
    /// nothing written).
    func apply(_ suggestion: CodePendingSuggestions.Pending) async -> CodeDiffCard? {
        let rel = suggestion.path
        guard tools.isWritable(rel), existing(rel) == .file else { return nil }
        let opened: CodeBufferInfo
        switch await openBuffer(rel) { case .success(let i): opened = i; case .failure: return nil }
        defer { session.releaseAgent(buffer: opened.buffer) }
        let buffer = opened.buffer
        guard let info = try? session.info(buffer: buffer), info.kind == .text,
              let text = try? session.wholeText(buffer: buffer) else { return nil }
        let target: String?
        if let old = suggestion.oldString, let new = suggestion.newString {
            target = Self.matched(old, new, all: suggestion.replaceAll, in: text)
        } else if let whole = suggestion.wholeText, suggestion.baseDigest == CodeAgentTools.hex(CodeAgentTools.digest(text)) {
            target = whole
        } else {
            target = nil
        }
        guard let target, target != text else { return nil }
        let edits = await CodeTextEdits.edits(from: text, to: target, session: session)
        guard let result = try? session.edit(buffer: buffer, revision: info.revision, edits: edits, origin: .senko) else { return nil }
        let after = (try? session.wholeText(buffer: buffer)) ?? target
        workspace?.engineEdited(buffer: buffer, result)
        _ = await save(buffer, rel: rel, after: result)
        let diff = await Self.diff(text, after, session: session)
        host.cards.setLive(suggestion.cardID, CodeCardStore.LiveEdit(session: ObjectIdentifier(session), buffer: buffer,
                                                                         afterDigest: CodeAgentTools.digest(after)))
        return CodeDiffCard(path: rel, diff: diff, revisionAfter: result.revision, state: .accepted)
    }

    /// The file's text isn't what the model's `revision` read (or the token is unknown): nothing is written, and a fresh
    /// token for the text as it is now comes back.
    private func stale(_ rel: String, text: String) -> EditorHostToolResult {
        fail("stale_revision", "\(rel) changed since that read; nothing was written. revision=\(tools.token(path: rel, text: text)). Read it again.")
    }

    private func refusal(for info: CodeBufferInfo, rel: String) -> EditorHostToolResult? {
        switch info.kind {
        case .text: return nil
        case .readOnly: return engineFailure(CodeFailure.readOnly, rel)
        case .binary: return engineFailure(CodeFailure.binary, rel)
        }
    }

    // MARK: file_write

    func write(_ args: ToolArguments, cardID: String) async -> EditorHostToolResult {
        let rel: String
        switch path(args) { case .success(let p): rel = p; case .failure(let f): return f.result }
        guard let content = args.string("content") else { return fail("invalid_args", "content is required.") }
        guard !isGitInternal(rel) else { return gitRefusal(rel) }
        let append = args.bool("append") ?? false
        let wanted = args.int("revision").map(UInt64.init)
        var created = false
        switch existing(rel) {
        case .folder:
            return fail("invalid_args", "\(rel) is a folder.")
        case .none:
            // Missing folders, then the file, through the engine.
            let parts = rel.split(separator: "/").map(String.init)
            for depth in 1..<max(1, parts.count) {
                let folder = parts.prefix(depth).joined(separator: "/")
                switch existing(folder) {
                case .folder: continue
                case .file: return fail("invalid_args", "\(folder) is a file, so \(rel) can't be made.")
                case .none:
                    do { try session.create(folder, dir: true) } catch { return engineFailure(error, folder) }
                    workspace?.engineCreated(folder)
                }
            }
            do { try session.create(rel, dir: false) } catch { return engineFailure(error, rel) }
            workspace?.engineCreated(rel)
            created = true
        case .file:
            break
        }
        let opened: CodeBufferInfo
        switch await openBuffer(rel) { case .success(let i): opened = i; case .failure(let f): return f.result }
        defer { session.releaseAgent(buffer: opened.buffer) }
        let buffer = opened.buffer
        do {
            // As in `edit`: the pending rule, then the revision, then the write at that revision.
            let waits = created ? false : await pending.shouldWait(path: rel)
            let info = try session.info(buffer: buffer)
            if let refusal = refusal(for: info, rel: rel) { return refusal }
            let text = try session.wholeText(buffer: buffer)
            let end = CodeTextPositions(text).end
            if (append || text.isEmpty) && content.isEmpty || (!append && text == content) {
                return done("\(created ? "Created" : "Wrote") \(rel) (\(content.utf8.count) bytes, unchanged) | revision=\(tools.token(path: rel, text: text))")
            }
            let proposed = append ? text + content : content
            let suggestion = CodePendingSuggestions.Pending(
                id: UUID().uuidString, path: rel, cardID: cardID, baseRevision: info.revision, oldString: nil,
                newString: nil, wholeText: proposed, replaceAll: false, baseDigest: CodeAgentTools.hex(CodeAgentTools.digest(text)))
            if waits { return await suggest(suggestion, rel: rel, text: text, proposed: proposed) }
            if !created, let wanted, !tools.isCurrent(wanted, path: rel, text: text) { return stale(rel, text: text) }
            let edit = append ? CodeTextEdit(start: end, end: end, text: content)
                : CodeTextEdit(start: CodePos(line: 0, col: 0), end: end, text: content)
            #if DEBUG
            await Self.beforeApplyForTests?(buffer)
            #endif
            let result: CodeCommandResult
            do {
                result = try session.edit(buffer: buffer, revision: info.revision, edits: [edit], origin: .senko)
                // As in `edit`: waited for by lsp_diagnostics from now on.
                workspace?.language?.senkoEdited(path: rel, language: opened.language, revision: result.revision)
            } catch CodeFailure.stale {
                // The person typed after the check: the whole text waits, shown against (and applying only to) the text
                // as it is now.
                let now = (try? session.wholeText(buffer: buffer)) ?? text
                let current = (try? session.info(buffer: buffer).revision) ?? info.revision
                let whole = append ? now + content : content
                let waiting = CodePendingSuggestions.Pending(
                    id: suggestion.id, path: rel, cardID: cardID, baseRevision: current, oldString: nil, newString: nil,
                    wholeText: whole, replaceAll: false, baseDigest: CodeAgentTools.hex(CodeAgentTools.digest(now)))
                return await suggest(waiting, rel: rel, text: now, proposed: whole)
            }
            // As in `edit`: the token is for Senko's own text, taken before the save.
            let after = (try? session.wholeText(buffer: buffer)) ?? ""
            let token = tools.token(path: rel, text: after)
            workspace?.engineEdited(buffer: buffer, result)
            if let failure = await save(buffer, rel: rel, after: result) { return failure }
            await record(cardID, rel: rel, before: text, after: after, revision: result.revision, buffer: buffer)
            let verb = created ? "Created" : append ? "Appended to" : "Wrote"
            return done("\(verb) \(rel) (\(content.utf8.count) bytes) | revision=\(token)")
        } catch {
            return engineFailure(error, rel)
        }
    }

    // MARK: file_search

    func search(_ args: ToolArguments) async -> EditorHostToolResult {
        guard let pattern = args.string("pattern"), !pattern.isEmpty else { return fail("invalid_args", "pattern is missing.") }
        var globs: [String: [String]] = [:]
        for key in ["include", "exclude"] {
            var found: [String] = []
            for raw in Self.list(args.values[key]) {
                guard let glob = relativeGlob(raw) else { return outside(raw) }
                if !glob.isEmpty { found.append(glob) }
            }
            globs[key] = found
        }
        let cap = max(1, min(Self.maxSearchResults, args.int("max_results") ?? Self.defaultSearchResults))
        let query = CodeQuery(pattern: pattern, regex: args.bool("regex") ?? false,
                              caseSensitive: args.bool("case_sensitive") ?? false,
                              include: globs["include"] ?? [], exclude: globs["exclude"] ?? [])
        let session = self.session
        // A Stop cancels this call; the search task is cancelled with it (and stops its engine job).
        let job = Task.detached(priority: .userInitiated) { () async -> Result<([CodeSearchMatch], Bool), Error> in
            do {
                let id = try session.searchStart(query, replacement: nil)
                defer { session.searchStop(id) }
                var matches: [CodeSearchMatch] = []
                var truncated = false
                var limited = 0
                while true {
                    if Task.isCancelled { truncated = true; break }
                    let page: (matches: [CodeSearchMatch], done: Bool, truncated: Bool)
                    do {
                        let polled = try session.searchPoll(id, max: 500)
                        page = (polled.matches, polled.done, polled.truncated)
                        limited = 0
                    } catch CodeFailure.limit {
                        // No room for an answer right now: wait a little, and give up after a while.
                        limited += 1
                        if limited > 50 { truncated = true; break }
                        try? await Task.sleep(for: .milliseconds(50))
                        continue
                    }
                    matches += page.matches
                    if matches.count >= cap { truncated = matches.count > cap || !page.done || page.truncated; break }
                    if page.done { truncated = page.truncated; break }
                    if page.matches.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
                }
                return .success((Array(matches.prefix(cap)), truncated))
            } catch {
                return .failure(error)
            }
        }
        let outcome = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
        switch outcome {
        case .failure(let error):
            if let bridge = error as? CodeNative.BridgeError, ["badPattern", "badGlob"].contains(bridge.code) {
                return fail("invalid_args", bridge.code == "badPattern" ? "pattern isn't a valid expression." : "a glob isn't valid.")
            }
            return engineFailure(error, pattern)
        case .success(let (matches, truncated)):
            guard !matches.isEmpty else { return done("No matches for \(pattern).") }
            var lines = matches.map { "\($0.path):\($0.line + 1): \($0.preview)" }
            if truncated { lines.append("truncated") }
            return done(lines.joined(separator: "\n"))
        }
    }

    /// A list argument: a JSON array of strings, or one comma-separated string.
    static func list(_ value: Any?) -> [String] {
        if let array = value as? [Any] { return array.compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        if let text = value as? String {
            return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return []
    }

    /// A glob relative to the project root: as given, or absolute under the guest root. Nil when it names a place outside
    /// the project (`..`, another absolute path, NUL).
    func relativeGlob(_ glob: String) -> String? {
        guard !glob.contains("\0"), !glob.split(separator: "/").contains("..") else { return nil }
        guard glob.hasPrefix("/") else { return glob }
        return tools.relative(glob)
    }

    // MARK: file_delete

    func delete(_ args: ToolArguments, cardID: String) async -> EditorHostToolResult {
        let rel: String
        switch path(args) { case .success(let p): rel = p; case .failure(let f): return f.result }
        guard !isGitInternal(rel) else { return gitRefusal(rel) }
        guard existing(rel) != .none else { return fail("not_found", "\(rel) doesn't exist.") }
        if let refusal = await unsavedEdits(under: rel) { return refusal }
        let allowed = await tools.ask(CodeApprovalRequest(toolUseID: EditorToolCall.id ?? cardID, kind: .deleteFile(path: rel), detail: rel, cardID: cardID))
        guard allowed else {
            return fail("authorization_denied", "The user declined deleting \(rel). Don't try another way.")
        }
        // The person may have typed while the card waited.
        if let refusal = await unsavedEdits(under: rel) { return refusal }
        do {
            if let workspace { try workspace.deleteEntryOrThrow(rel) } else { _ = try session.delete(rel) }
        } catch {
            return engineFailure(error, rel)
        }
        return done("Deleted \(rel) (moved to the project's trash).")
    }

    /// Delete never drops the person's typing: the open tabs at or under `rel` are saved first, and one that stays
    /// unsaved (changed on disk, a failed save, recovered edits) or a recovery copy under `rel` refuses the delete.
    private func unsavedEdits(under rel: String) async -> EditorHostToolResult? {
        guard let workspace else { return nil }
        try? await workspace.saveNow()
        let recovered = await workspace.coordinator.recoveries(in: workspace.project.id).keys.contains { codePath($0, isWithin: rel) }
        guard workspace.hasUnsavedTabs(under: rel) || recovered else { return nil }
        return fail("unsaved_changes", "\(rel) has unsaved edits open in the editor; nothing was deleted. Ask the user to save or discard them first.")
    }
}

/// Positions in a buffer's text (lines joined by "\n") as the engine counts them: line, and UTF-16 column.
struct CodeTextPositions {
    private let text: String
    /// UTF-16 offset where each line starts.
    private let starts: [Int]

    init(_ text: String) {
        self.text = text
        var starts = [0]
        for (offset, unit) in text.utf16.enumerated() where unit == 0x0A { starts.append(offset + 1) }
        self.starts = starts
    }

    func position(_ index: String.Index) -> CodePos {
        position(utf16: text.utf16.distance(from: text.startIndex, to: index))
    }

    /// The UTF-16 offset of `pos` (clamped to its line and the text).
    func offset(_ pos: CodePos) -> Int {
        let line = min(Int(pos.line), starts.count - 1)
        let lineEnd = line + 1 < starts.count ? starts[line + 1] - 1 : text.utf16.count
        return min(starts[line] + Int(pos.col), lineEnd)
    }

    func position(utf16 offset: Int) -> CodePos {
        // The last line start at or before `offset`.
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return CodePos(line: UInt32(low), col: UInt32(offset - starts[low]))
    }

    /// Just past the last character.
    var end: CodePos { position(text.endIndex) }
}
