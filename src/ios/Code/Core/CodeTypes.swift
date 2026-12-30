import Foundation

// Codable twins of the engine's JSON (src/shared/core/include/senko_code.h) and Code's app-data records. Positions
// are {line, col}, col in UTF-16 code units, as the engine counts them. Android twin: code/core/CodeTypes.kt.

/// The `se_call` actions, as the C enum numbers them.
enum CodeAction: UInt32, Sendable {
    case openProject = 1, closeProject, release, openFile, closeFile, info, lines, edit, undo, redo, save, listDir,
         rescan, create, rename, delete, search, searchCancel, replaceAll, bracket, folds, expandSelection,
         cloneStart, clonePoll, cloneCancel, command, find, findFiles, searchStart, searchPoll, searchStop, saveCopy
    // Phase 3 (33 to 39 are unused): numbered by hand, since they don't follow on.
    case textDiff = 40, classifyCommand = 41
    // Phase 4: the engine's state folder (SE_CONFIGURE), the device key's public half (SE_SSH_PUBLIC_KEY), pinned host
    // keys (SE_SSH_TRUST, SE_SSH_FORGET), a build machine's connection test (SE_SSH_TEST, a job) and the mirror sync
    // (SE_SYNC, a job). All but SE_SYNC take project 0.
    case configure = 90, sshPublicKey = 112, sshTrust = 113, sshForget = 114, sshTest = 115, sync = 116
    // Phase 4 Task 5: jobs (SE_JOB_WAIT, SE_JOB_CANCEL) and git (SE_GIT_*, 95 to 111).
    case jobWait = 91, jobCancel = 92
    // Phase 4 Task 9: typed input and the terminal's size for a run's job (SE_JOB_INPUT, SE_JOB_RESIZE), a run on a
    // build machine (SE_RUN_REMOTE, a job that syncs first) and run suggestions from the project's files (SE_RUN_SUGGEST).
    case jobInput = 93, jobResize = 94, runRemote = 117, runSuggest = 118
    // A chat's run in a build machine's work folder, with no project and no sync (SE_SSH_RUN, a job; project 0).
    case sshRun = 121
    case gitStatus = 95, gitDiff = 96, gitStage = 97, gitUnstage = 98, gitCommit = 99, gitBranches = 100,
         gitBranchCreate = 101, gitCheckout = 102, gitStash = 103, gitLog = 104, gitRemotes = 105, gitFetch = 106,
         gitPull = 107, gitPush = 108, gitConflicts = 109, gitResolve = 110, gitAbortMerge = 111,
         // Task 10a fix round 1: what a push would send, from the remote's own answer (a job), and the person's
         // discard of a merge started outside Senko.
         gitOutgoing = 119, gitDiscardMerge = 120,
         // The person's Create repository in a project that has none (SE_GIT_INIT).
         gitInit = 122
    // Phase 5: language servers on a build machine (SE_LSP_*, 60 to 77; 63 to 65 stay reserved) and the device's own
    // word completion and outline (SE_WORD_COMPLETE, SE_OUTLINE).
    case lspServers = 60, lspStart = 61, lspStop = 62, lspWait = 66, lspRequest = 67, lspCancel = 68, lspDiagnostics = 69,
         lspApply = 70, lspLog = 71, lspPeek = 72, wordComplete = 73, outline = 74, lspPlan = 75, lspSyncRestart = 76,
         lspPreviewEdit = 77
}

/// A project's stable id (an extended attribute on its folder, see `CodeStore`). Phase 3 uses it as the project
/// chat's document id, so it never changes for the same folder.
struct CodeProjectID: Hashable, Codable, Sendable, CustomStringConvertible {
    let raw: UUID
    init(raw: UUID = UUID()) { self.raw = raw }
    var description: String { raw.uuidString }
}

/// Where a project lives: a folder directly in Code's library, by name, or a folder the user opened (a
/// security-scoped bookmark, kept in app data).
enum CodeProjectLocation: Codable, Hashable, Sendable {
    case library(name: String)
    case bookmark(Data)
}

/// One recent project, as the registry in app data keeps it.
struct CodeRecent: Codable, Identifiable, Hashable, Sendable {
    let id: CodeProjectID
    var title: String
    var location: CodeProjectLocation
    var lastOpened: Date
    var isGit: Bool
    /// A library project renamed while it was open: `title` has the name already, and its folder takes it once nobody
    /// holds the project (`CodeStore.settleName`).
    var pendingName: String? = nil

    init(id: CodeProjectID, title: String, location: CodeProjectLocation, lastOpened: Date, isGit: Bool) {
        self.id = id; self.title = title; self.location = location; self.lastOpened = lastOpened; self.isGit = isGit
    }

    /// Fields past id, title and location take a default when missing, so a field added later (always optional or
    /// defaulted) never makes an older registry unreadable.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(CodeProjectID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        location = try c.decode(CodeProjectLocation.self, forKey: .location)
        lastOpened = try c.decodeIfPresent(Date.self, forKey: .lastOpened) ?? .distantPast
        isGit = try c.decodeIfPresent(Bool.self, forKey: .isGit) ?? false
        pendingName = try c.decodeIfPresent(String.self, forKey: .pendingName)
    }
}

struct CodePos: Codable, Hashable, Sendable {
    var line: UInt32
    var col: UInt32
}

/// A selection; `anchor == head` for a caret.
struct CodeSel: Codable, Hashable, Sendable {
    var anchor: CodePos
    var head: CodePos
    init(anchor: CodePos, head: CodePos) { self.anchor = anchor; self.head = head }
    init(caret: CodePos) { self.init(anchor: caret, head: caret) }
}

struct CodeTabState: Codable, Hashable, Sendable {
    var path: String
    var selections: [CodeSel]
    var scrollLine: UInt32
    /// The tab's recency (`CodeTab.lastUsed`), so the tab limit closes the right tab after a relaunch; nil in a state
    /// written before it was kept.
    var lastUsed: UInt64?

    init(path: String, selections: [CodeSel], scrollLine: UInt32, lastUsed: UInt64? = nil) {
        self.path = path; self.selections = selections; self.scrollLine = scrollLine; self.lastUsed = lastUsed
    }
}

/// A project's editor state (tabs, cursors, tree, quick open's recent files and panes), kept in app data, never in
/// the project folder. A field missing from a state written by an earlier build takes its default.
struct CodeProjectState: Codable, Hashable, Sendable {
    var tabs: [CodeTabState] = []
    var activeTab: Int? = nil
    var expandedFolders: [String] = []
    var paneWidths: [String: Double] = [:]
    /// Files opened in a tab, newest first.
    var recentFiles: [String] = []
    /// The mode shown (`CodePhoneTab` raw value). An older state's "senko", or nil, opens on Senko over the editor.
    var phoneTab: String?
    /// Files hidden in the wide layout.
    var filesHidden = false
    /// Senko's panel was open; nil in an older state (`CodeStateSaver.senkoOpen`).
    var senkoOpen: Bool?

    init(tabs: [CodeTabState] = [], activeTab: Int? = nil, expandedFolders: [String] = [],
         paneWidths: [String: Double] = [:], recentFiles: [String] = [], phoneTab: String? = nil, filesHidden: Bool = false,
         senkoOpen: Bool? = nil) {
        self.tabs = tabs; self.activeTab = activeTab; self.expandedFolders = expandedFolders
        self.paneWidths = paneWidths; self.recentFiles = recentFiles; self.phoneTab = phoneTab; self.filesHidden = filesHidden
        self.senkoOpen = senkoOpen
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try c.decodeIfPresent([CodeTabState].self, forKey: .tabs) ?? []
        activeTab = try c.decodeIfPresent(Int.self, forKey: .activeTab)
        expandedFolders = try c.decodeIfPresent([String].self, forKey: .expandedFolders) ?? []
        paneWidths = try c.decodeIfPresent([String: Double].self, forKey: .paneWidths) ?? [:]
        recentFiles = try c.decodeIfPresent([String].self, forKey: .recentFiles) ?? []
        phoneTab = try c.decodeIfPresent(String.self, forKey: .phoneTab)
        filesHidden = try c.decodeIfPresent(Bool.self, forKey: .filesHidden) ?? false
        senkoOpen = try c.decodeIfPresent(Bool.self, forKey: .senkoOpen)
    }
}

enum CodeFileKind: String, Codable, Sendable {
    case text, readOnly, binary
}

/// SE_OPEN_FILE / SE_INFO.
struct CodeBufferInfo: Codable, Hashable, Sendable {
    let buffer: UInt64
    let path: String
    let revision: UInt64
    let kind: CodeFileKind
    /// Why a read-only file is read-only: "tooLarge" (over 16 MiB) or "longLine" (a line over 64 KiB). The engine's
    /// English `reason` is not read.
    let readOnlyReason: String?
    let lineCount: UInt32
    let lineEnding: String
    let dirty: Bool
    let language: String
}

/// One highlighted range of a line, in UTF-16 columns; `scope` indexes the session's `scopes`.
struct CodeSpan: Codable, Hashable, Sendable {
    let start: UInt32
    let end: UInt32
    let scope: UInt32

    init(start: UInt32, end: UInt32, scope: UInt32) { self.start = start; self.end = end; self.scope = scope }

    init(from decoder: Decoder) throws {
        var row = try decoder.unkeyedContainer()
        start = try row.decode(UInt32.self)
        end = try row.decode(UInt32.self)
        scope = try row.decode(UInt32.self)
    }

    func encode(to encoder: Encoder) throws {
        var row = encoder.unkeyedContainer()
        try row.encode(start)
        try row.encode(end)
        try row.encode(scope)
    }
}

struct CodeStyledLine: Codable, Hashable, Sendable {
    let text: String
    let spans: [CodeSpan]
    /// A line cut at `maxCols`: its whole length in UTF-16 columns (`text` holds the cut part). Nil for an uncut line.
    var length: UInt32? = nil
    /// False while the engine's parse of this revision is still running: the text is current, the spans are not there
    /// yet (never cached as final). Nil or true: final for that revision.
    var styled: Bool? = nil

    init(text: String, spans: [CodeSpan], length: UInt32? = nil, styled: Bool? = nil) {
        self.text = text; self.spans = spans; self.length = length; self.styled = styled
    }

    /// Cut at `maxCols` (a read-only file's very long line).
    var isCut: Bool { length.map { $0 > UInt32(text.utf16.count) } ?? false }
    /// The engine's spans for this line are final.
    var isStyled: Bool { styled ?? true }
}

/// SE_LINES: the lines, and whether the whole answer is styled (false while a parse runs).
struct CodeLinesAnswer: Codable, Hashable, Sendable {
    let lines: [CodeStyledLine]
    let scopes: [String]?
    var styled: Bool? = nil
}

/// SE_SAVE: the revision now on disk, the buffer's current one, and whether the text still differs from what was
/// written (an edit landed during the write).
struct CodeSaveResult: Codable, Hashable, Sendable {
    let savedRevision: UInt64
    let revision: UInt64
    let dirty: Bool
}

/// An editor command (SE_COMMAND's `command`): `{"insert":{"text":s}}`, `{"insertPair":{"open":s,"close":s}}` or a
/// name. `insertPair` puts both around every selection, or at every caret with the caret between them (the bar's
/// bracket keys); `insertTab` puts the indent unit at every caret, or indents with any selection (the bar's Tab).
enum CodeCommand: Hashable, Sendable, Encodable {
    case insert(String)
    case insertPair(open: String, close: String)
    case insertTab, newLine, deleteBackward, deleteForward, deleteWordBackward, indent, outdent, toggleLineComment,
         moveLineUp, moveLineDown, duplicateLine, selectNextMatch, expandSelection, selectAll

    var name: String? {
        switch self {
        case .insert, .insertPair: nil
        case .insertTab: "insertTab"
        case .newLine: "newLine"
        case .deleteBackward: "deleteBackward"
        case .deleteForward: "deleteForward"
        case .deleteWordBackward: "deleteWordBackward"
        case .indent: "indent"
        case .outdent: "outdent"
        case .toggleLineComment: "toggleLineComment"
        case .moveLineUp: "moveLineUp"
        case .moveLineDown: "moveLineDown"
        case .duplicateLine: "duplicateLine"
        case .selectNextMatch: "selectNextMatch"
        case .expandSelection: "expandSelection"
        case .selectAll: "selectAll"
        }
    }

    func encode(to encoder: Encoder) throws {
        if case .insert(let text) = self {
            try ["insert": ["text": text]].encode(to: encoder)
        } else if case .insertPair(let open, let close) = self {
            try ["insertPair": ["open": open, "close": close]].encode(to: encoder)
        } else {
            var single = encoder.singleValueContainer()
            try single.encode(name)
        }
    }
}

/// The plan's name for an editor command (`CodeTextView.onCommand`).
typealias CodeEditorCommand = CodeCommand

struct CodeCommandRequest: Encodable, Hashable, Sendable {
    var buffer: UInt64
    var revision: UInt64
    var selections: [CodeSel]
    var command: CodeCommand
}

/// Lines `first..<first+removed` of the old text are now `first..<first+inserted`.
struct CodeLineChange: Codable, Hashable, Sendable {
    let first: UInt32
    let removed: UInt32
    let inserted: UInt32
}

struct CodeCommandResult: Codable, Hashable, Sendable {
    let revision: UInt64
    let selections: [CodeSel]
    let changed: CodeLineChange?
}

/// One SE_EDIT change: `start..<end` (UTF-16 columns) becomes `text`.
struct CodeTextEdit: Codable, Hashable, Sendable {
    var start: CodePos
    var end: CodePos
    var text: String
}

/// Who made an edit: the person typing, or Senko (a Senko edit is always an undo step of its own).
enum CodeOrigin: String, Codable, Sendable {
    case user, senko
}

/// SE_TEXT_DIFF: a line diff of two texts.
struct CodeTextDiff: Codable, Hashable, Sendable {
    let hunks: [CodeHunk]
    let added: Int
    let removed: Int
    let truncated: Bool
}

/// One change of a diff: `old` (from 0-based line `oldStart` of the old text) became `new` (from line `newStart`), with
/// unchanged context lines `before` and `after` it.
struct CodeHunk: Codable, Hashable, Sendable {
    let oldStart: Int
    let newStart: Int
    let old: [String]
    let new: [String]
    let before: [String]
    let after: [String]
}

/// What a shell command would do that the person approves first (SE_CLASSIFY_COMMAND). `unparsed`: the classifier can't
/// tell what runs (it asks like any other risk). A name this build doesn't know reads as `unparsed`.
enum CodeRisk: String, Codable, Hashable, Sendable, CaseIterable {
    case commit, push, openPr, deleteFiles, rewriteHistory, installPackages, unparsed

    init(from decoder: Decoder) throws {
        self = CodeRisk(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unparsed
    }
}

/// SE_LIST_DIR: one level, folders first.
struct CodeEntry: Codable, Hashable, Sendable {
    let path: String
    let dir: Bool
    let ignored: Bool
}

/// SE_FIND_FILES: a file quick open found; `hits` are the UTF-16 offsets in `path` of the matched characters.
struct CodeFileHit: Codable, Hashable, Sendable {
    let path: String
    let score: UInt32
    let hits: [UInt32]
}

/// SE_RESCAN.
struct CodeChange: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case created, modified, deleted }
    let kind: Kind
    let path: String
}

/// A search (SE_SEARCH, SE_FIND, SE_REPLACE_ALL).
struct CodeQuery: Codable, Hashable, Sendable {
    var pattern: String
    var regex = false
    var caseSensitive = false
    var wholeWord = false
    var include: [String] = []
    var exclude: [String] = []
}

/// SE_FIND: one match in a buffer; `replacement` is what a replace would put there, when asked with one.
struct CodeFindMatch: Codable, Hashable, Sendable {
    var start: CodePos
    var end: CodePos
    var replacement: String? = nil
}

/// SE_SEARCH: one match in a file on disk. `line` counts from 0; `start` and `end` are UTF-16 columns in `preview`
/// (the line, cut to its first 1 KiB); `replacement` as for `CodeFindMatch` (nil past the preview).
struct CodeSearchMatch: Codable, Hashable, Sendable {
    let path: String
    let line: UInt32
    let start: UInt32
    let end: UInt32
    let preview: String
    var replacement: String? = nil
}

/// A file's time and size on disk, as a project replace compares them.
struct CodeDiskStamp: Hashable, Sendable {
    let modified: Date
    let size: UInt64
}

/// Part of a project search's answer, in path order; `stamps` are the disk stamps of its files when it was read.
struct CodeSearchPage: Hashable, Sendable {
    var matches: [CodeSearchMatch]
    var truncated: Bool
    var stamps: [String: CodeDiskStamp] = [:]
    /// Files not read because they are reached through a link (final on the last page).
    var skipped = 0
}

/// SE_REPLACE_ALL: a file that changed. An open file's `buffer` and new revision; a closed one has revision 0.
struct CodeReplaced: Codable, Hashable, Sendable {
    let path: String
    let revision: UInt64
    var buffer: UInt64? = nil
    /// An open file's changed lines (refetch only those).
    var changed: CodeLineChange? = nil
}

enum CodeClonePhase: String, Codable, Sendable {
    case connecting, receiving, resolving, checkingOut, done, failed
}

enum CodeCloneFailure: String, Codable, Sendable, CaseIterable {
    case network, authRequired, notFound, tls, unsupportedUrl, tooLarge, nameTaken, cancelled, io
    /// SSH clones (Task 6b): the machine's host key isn't pinned yet, or differs from the pin.
    case hostKeyUnknown, hostKeyChanged
    /// A code this build doesn't know (a later engine): a general sentence.
    case other

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodeCloneFailure(rawValue: raw) ?? .other
    }
}

/// How a clone signs in: anonymous (nil), or with the GitHub token from the integration (`"auth":"github"`; the
/// engine asks the credential provider only for github.com).
enum CodeCloneAuth: String, Codable, Sendable {
    case github
}

/// SE_CLONE_POLL / SE_CLONE_CANCEL.
struct CodeCloneState: Codable, Hashable, Sendable {
    var phase: CodeClonePhase
    var receivedBytes: UInt64 = 0
    var objects: UInt64 = 0
    var totalObjects: UInt64 = 0
    var failure: CodeCloneFailure? = nil
    var path: String? = nil
}

/// What Code's operations throw. A bridge status that maps to none of these (SE_PANIC, an unexpected refusal) comes
/// through as `CodeNative.BridgeError`.
enum CodeFailure: LocalizedError, Equatable, Sendable {
    case invalidPath, invalidName, nameTaken, stale, diskChanged, notOpen, readOnly, binary, limit
    /// The file is being saved: a rename or delete of it waits until the save returns (engine code `busy`).
    case busy
    /// Rename, delete or remove from recents of a project a workspace still has open.
    case inUse
    /// The project already has a workspace in another window (one live workspace per project).
    case openElsewhere
    case storage(String)
    case clone(CodeCloneFailure)
    case bookmarkStale
    /// A build machine whose host key isn't pinned yet, or whose key differs from the pin (SSH, Tasks 6–7).
    case hostKeyUnknown, hostKeyChanged
    /// The folder at a build machine's mirror place isn't this project's mirror from this device (sync, Task 8).
    case notMirror
    /// Open files with unsaved edits a git action would leave behind (engine code `dirty`): save them first.
    case dirty([String])
    /// A git action the engine refused, or a git job's failure (Task 5): its stable code and detail.
    case git(CodeGitError)
    /// A folder on the way to the file (or the file itself) is a link now: nothing was written (save, create, rename;
    /// engine code `linkInPath`). A save keeps the text in the buffer, unsaved.
    case linkInPath

    // No user-facing text here: the UI maps each case to its localized string (CodeMessages.swift).

    /// The failure a bridge error stands for, or the bridge error itself when none fits. Decided by the engine's
    /// stable `code` (senko_code.h), never by its English message. The SSH and mirror codes (`hostKeyUnknown`,
    /// `hostKeyChanged`, `notMirror`) are decoded only for git, SSH and job answers (`fromGit`, `job`), never here, as on
    /// Android.
    static func from(_ error: CodeNative.BridgeError) -> Error {
        switch error.status {
        case CodeNative.Status.stale: return CodeFailure.stale
        case CodeNative.Status.diskChanged: return CodeFailure.diskChanged
        case CodeNative.Status.handle: return CodeFailure.notOpen
        case CodeNative.Status.limit: return CodeFailure.limit
        case CodeNative.Status.io: return CodeFailure.storage("io")
        case CodeNative.Status.invalid:
            switch error.code {
            case "exists": return CodeFailure.nameTaken
            case "readOnly": return CodeFailure.readOnly
            case "binary": return CodeFailure.binary
            case "badPath", "escapes": return CodeFailure.invalidPath
            case "badName": return CodeFailure.invalidName
            case "busy": return CodeFailure.busy
            case "linkInPath": return CodeFailure.linkInPath
            default: return error
            }
        default: return error
        }
    }

    /// The SSH or mirror failure a code stands for, whatever status it came with, for git, SSH and job answers only
    /// (`fromGit`, `job`). Nil for codes with no case of their own.
    static func code(_ code: String) -> CodeFailure? {
        switch code {
        case "hostKeyUnknown": .hostKeyUnknown
        case "hostKeyChanged": .hostKeyChanged
        case "notMirror": .notMirror
        default: nil
        }
    }

    /// A git action's refusal (SE_GIT_*, only those: other actions share codes such as "stale", the buffer revision's,
    /// whose answers must stay `from`'s): the git failure its code stands for, with its detail, else `from`'s.
    static func fromGit(_ error: CodeNative.BridgeError) -> Error {
        if let failure = code(error.code) { return failure }
        if let failure = git(error.code, detail: error.detail) { return failure }
        return from(error)
    }

    /// The git failure a code stands for (`CodeGitError.codes`), with its detail; nil for other codes.
    static func git(_ code: String, detail: CodeFailureDetail?) -> CodeFailure? {
        if code == "dirty" { return .dirty(detail?.paths ?? []) }
        guard CodeGitError.codes.contains(code) else { return nil }
        return .git(CodeGitError(code: code, paths: detail?.paths ?? [], kept: detail?.kept ?? [], pull: detail?.pull ?? false))
    }

    /// A job's failure (its last update's result): the code's own case, else the git failure, else a general one.
    static func job(_ body: CodeJobFailureBody) -> CodeFailure {
        if let failure = code(body.failure) { return failure }
        if body.failure == "io" { return .storage("io") }
        if let failure = git(body.failure, detail: body.detail) { return failure }
        return .git(CodeGitError(code: body.failure))
    }
}

/// The `detail` of a refusal (senko_code.h): the paths it names, the files a pull's undo left as they were, and
/// whether a stopped checkout is a pull's. Other members are not read.
struct CodeFailureDetail: Codable, Equatable, Sendable {
    var paths: [String]?
    var kept: [String]?
    var pull: Bool?
    /// SSH host keys (`hostKeyUnknown`: host, port, fingerprint; `hostKeyChanged`: host, port, expected, actual): the
    /// machine's text, shown only through `CodeVisibleText`.
    var host: String?
    var port: Int?
    var fingerprint: String?
    var expected: String?
    var actual: String?
    /// `badPath` from a language-server plan or start: the kind of the machine's `PATH` entry that blocks it ("empty",
    /// "relative", "project", "unreadable"). Never the entry itself.
    var pathEntry: String?
    /// `previewTruncated` (SE_LSP_APPLY): how many changes the preview left unlisted.
    var unlisted: Int?
}

/// A job's failure result: `{"failure":code,"message":s,"detail":v}` (the message is never shown).
struct CodeJobFailureBody: Codable, Equatable, Sendable {
    let failure: String
    var detail: CodeFailureDetail?

    init(failure: String, detail: CodeFailureDetail?) { self.failure = failure; self.detail = detail }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        failure = try c.decode(String.self, forKey: .failure)
        // A detail of another shape (an SSH host's) never loses the code.
        detail = try? c.decodeIfPresent(CodeFailureDetail.self, forKey: .detail)
    }
}

/// A git refusal by its stable code (the engine's, or `noJob` for a job the engine forgot), with the paths its detail
/// names. Shown through `CodeGitMessages`, never with the engine's text.
struct CodeGitError: Error, Equatable, Sendable {
    let code: String
    var paths: [String] = []
    var kept: [String] = []
    var pull = false

    /// The codes git actions and jobs answer that no other Code action uses ("dirty" is `CodeFailure.dirty`; "busy",
    /// "exists", "badPath" and "io" keep the meaning they have everywhere).
    static let codes: Set<String> = [
        "notRepo", "unsafeRepo", "conflict", "staleHunk", "nothingToCommit", "checkoutIncomplete", "markersRemain",
        "notMerging", "merging", "badRemote", "notConfigured", "cancelled", "auth", "network", "tls", "notFound", "rejected",
        "stale", "tooLarge", "unsupportedUrl", "noJob", "outsideMerge",
    ]
}
