import Foundation

// A language server's edits as the person reviews and applies them (Phase 5 Tasks 8b and 9b): the engine holds the edit
// behind a handle (`Held`), shows it whole through SE_LSP_PREVIEW_EDIT and applies exactly that preview, by its handle,
// through SE_LSP_APPLY (senko_code.h; task-7a8a9a-report.md "Shapes"). Every text in a preview (old and new text, paths)
// is untrusted: shown exactly, hidden characters visible, never cut by the UI, never logged, never handed to Senko.
// Android twin: code/core/CodeEditTypes.kt.

/// A rename's, a code action's or a format's answer: an edit the engine keeps (preview it by its handle), or not offered.
enum CodeHeldEdit: Equatable, Sendable {
    case edit(String)
    /// Not offered, nothing kept: "outsideProject", "protectedPath", "deletesFiles", "badEdit", "tooLarge".
    case unavailable(String)

    init?(_ json: CodeJSON) {
        guard case .object(let object) = json else { return nil }
        if case .string(let handle)? = object["edit"], !handle.isEmpty { self = .edit(handle) }
        else if case .string(let code)? = object["unavailable"] { self = .unavailable(code) }
        else { return nil }
    }
}

/// `prepareRename`: null (nothing to rename here) | `{"range","placeholder"?}` | `{"defaultBehavior"}`.
enum CodePrepareRename: Equatable, Sendable {
    case nothing
    case range(CodeLspRange, placeholder: String?)
    /// The server leaves it to the editor: the identifier under the caret.
    case defaultBehavior

    init?(_ json: CodeJSON) {
        switch json {
        case .null: self = .nothing
        case .object(let object):
            if let range = CodeJSON.object(object).decode(PrepareRange.self) {
                self = .range(range.range, placeholder: range.placeholder)
            } else if object["defaultBehavior"] != nil {
                self = .defaultBehavior
            } else {
                return nil
            }
        default: return nil
        }
    }

    private struct PrepareRange: Decodable {
        let range: CodeLspRange
        let placeholder: String?
    }
}

/// SE_LSP_PREVIEW_EDIT's answer: every file with its counts and every listed change whole; `unlisted` changes past the
/// listing caps (2,000 changes / 4 MiB) are never applied (SE_LSP_APPLY refuses `previewTruncated`).
struct CodeEditPreview: Decodable, Equatable, Sendable {
    struct Change: Decodable, Equatable, Sendable {
        let start: CodePos
        let end: CodePos
        /// The text the change replaces and the text it puts in: whole, untrusted.
        let old: String
        let new: String
    }

    struct File: Decodable, Equatable, Sendable {
        enum Op: String, Decodable, Sendable { case edit, create, rename }

        /// The name before the edit.
        let path: String
        let op: Op
        /// A rename's new name.
        let newPath: String?
        /// Applied to the open buffer (unsaved, one undo step), else written to the file.
        let open: Bool
        let edits: Int
        /// More edits than listed.
        let more: Bool
        let changes: [Change]

        private enum CodingKeys: String, CodingKey { case path, op, newPath, open, edits, more, changes }

        init(path: String, op: Op = .edit, newPath: String? = nil, open: Bool = false, edits: Int? = nil, more: Bool = false,
             changes: [Change] = []) {
            self.path = path
            self.op = op
            self.newPath = newPath
            self.open = open
            self.edits = edits ?? changes.count
            self.more = more
            self.changes = changes
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            op = try c.decode(Op.self, forKey: .op)
            newPath = try c.decodeIfPresent(String.self, forKey: .newPath)
            open = try c.decodeIfPresent(Bool.self, forKey: .open) ?? false
            edits = try c.decode(Int.self, forKey: .edits)
            more = try c.decodeIfPresent(Bool.self, forKey: .more) ?? false
            changes = try c.decodeIfPresent([Change].self, forKey: .changes) ?? []
        }
    }

    /// The handle SE_LSP_APPLY takes (used up by the apply).
    let preview: String
    let files: [File]
    let fileCount: Int
    let editCount: Int
    let truncated: Bool
    let unlisted: Int

    private enum CodingKeys: String, CodingKey { case preview, files, fileCount, editCount, truncated, unlisted }

    init(preview: String, files: [File], fileCount: Int? = nil, editCount: Int? = nil, truncated: Bool = false, unlisted: Int = 0) {
        self.preview = preview
        self.files = files
        self.fileCount = fileCount ?? files.count
        self.editCount = editCount ?? files.reduce(0) { $0 + $1.edits }
        self.truncated = truncated
        self.unlisted = unlisted
    }

    /// A preview that doesn't read is refused whole (never half shown).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preview = try c.decode(String.self, forKey: .preview)
        files = try c.decode([File].self, forKey: .files)
        fileCount = try c.decode(Int.self, forKey: .fileCount)
        editCount = try c.decode(Int.self, forKey: .editCount)
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
        unlisted = max(0, try c.decodeIfPresent(Int.self, forKey: .unlisted) ?? 0)
    }

    /// Everything was listed (nothing the person can't see would be applied).
    var listedWhole: Bool { unlisted == 0 && !truncated && !files.contains(where: \.more) }

    /// The one file a format touches: exactly `path`, edited in place, no create, no rename, everything listed.
    func isOnlyEdits(of path: String) -> Bool {
        listedWhole && files.count == 1 && fileCount == 1 && files[0].op == .edit && files[0].path == path && files[0].newPath == nil
    }
}

/// SE_LSP_APPLY's answer: each file (by its name after a rename), an open buffer's new revision (0: written on disk) and
/// the host's buffer id.
struct CodeApplyAnswer: Decodable, Equatable, Sendable {
    struct File: Decodable, Equatable, Sendable {
        let path: String
        let revision: UInt64
        let buffer: UInt64?
    }

    let files: [File]
}

/// Why a server's edit was not offered, not previewed or not applied: the engine's code (never its message) with the
/// paths it names, said plainly. `applyIncomplete` is the one case where something changed: the paths left changed.
struct CodeEditRefusal: Error, Equatable, Sendable {
    let code: String
    var paths: [String] = []
    var unlisted = 0

    /// The project closed meanwhile: nothing to say.
    static let closed = CodeEditRefusal(code: "closed")

    init(code: String, paths: [String] = [], unlisted: Int = 0) {
        self.code = code
        self.paths = paths
        self.unlisted = unlisted
    }

    init(_ error: Error) {
        guard let bridge = error as? CodeNative.BridgeError else {
            self.init(code: "failed")
            return
        }
        if bridge.status == CodeNative.Status.handle || bridge.code == "cancelled" {
            self.init(code: "closed")
            return
        }
        let code = bridge.code.isEmpty ? (bridge.status == CodeNative.Status.stale ? "stale" : "failed") : bridge.code
        self.init(code: code, paths: bridge.detail?.paths ?? [], unlisted: bridge.detail?.unlisted ?? 0)
    }

    /// The files named, each shown plain (hidden characters escaped), one per line.
    private var named: String { paths.map(CodeVisibleText.plain).joined(separator: "\n") }

    /// What the person reads. `closedPaths`: the named files that have no open tab (their copy on the machine is what the
    /// server read: "Sync and restart" updates it).
    func message(closedPaths: Set<String> = []) -> String {
        switch code {
        case "stale":
            var text = paths.isEmpty
                ? AppLocalized("This changed since the language server answered, so nothing was changed. Try again.")
                : AppLocalized("These files changed since the language server answered, so nothing was changed:\n\(named)")
            let closed = paths.filter(closedPaths.contains)
            if !closed.isEmpty {
                text += "\n\n" + AppLocalized("The build machine’s copy of a file that isn’t open here is older than the file. “Sync and restart” in Language server updates it; then try again.")
            } else if !paths.isEmpty {
                text += "\n\n" + AppLocalized("Try again.")
            }
            return text
        case "previewTruncated":
            return AppLocalized("This change is too large to show in full, so it wasn’t applied. Do it in smaller parts.")
        case "tooLarge":
            return paths.isEmpty
                ? AppLocalized("This change is too large for Code to apply. Do it in smaller parts.")
                : AppLocalized("A change in these files is too large to show in full, so Code doesn’t apply it:\n\(named)")
        case "deletesFiles":
            return AppLocalized("This change would delete files; Code doesn’t delete files for a language server.")
        case "linkInPath":
            return AppLocalized("A folder on the way to these files is now a link, so nothing was changed:\n\(named)")
        case "badPath", "escapes":
            return AppLocalized("This change names a path outside the project or inside .git, so nothing was changed.")
        case "outsideProject":
            return AppLocalized("This change reaches files outside the project, so Code doesn’t apply it.")
        case "protectedPath":
            return AppLocalized("This change would write inside .git, so Code doesn’t apply it.")
        case "applyIncomplete":
            return AppLocalized("Applying this failed partway, and Code couldn’t put these files back; they were left changed:\n\(named)\n\nEverything else was put back.")
        case "exists":
            return AppLocalized("Something already exists at these names, so nothing was changed:\n\(named)")
        case "notFile":
            return AppLocalized("This change renames something that isn’t a file, so nothing was changed:\n\(named)")
        case "binary", "readOnly":
            return AppLocalized("These files can’t be edited here, so nothing was changed:\n\(named)")
        case "limit":
            return AppLocalized("This change would make these files larger than 16 MB, so nothing was changed:\n\(named)")
        case "badEdit":
            return AppLocalized("The language server sent a change Code can’t apply, so nothing was changed.")
        case "busy":
            return AppLocalized("Another change or a save is under way, so nothing was changed. Try again in a moment.")
        case "badRequest":
            return AppLocalized("This preview can’t be used any more (it was used, or its server stopped). Ask again.")
        case "noServer":
            return AppLocalized("This needs the language server for this file, and it isn’t running. Start it from Language server.")
        case "noEdit":
            return AppLocalized("The language server offered no change for this.")
        default:
            return AppLocalized("Code couldn’t apply this change, and nothing was changed.")
        }
    }
}
