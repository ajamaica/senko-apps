import Foundation

/// One file's matches in project search, in line order.
struct CodeFileMatches: Identifiable, Hashable, Sendable {
    let path: String
    var matches: [CodeSearchMatch]
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
}

/// A file as the replace preview saw it: its tab's revision when a tab had it open (and saved), its time and size on
/// disk when the search read it. A file a tab still had unsaved after the search's flush has neither, so it is skipped.
struct CodeFileStamp: Hashable, Sendable {
    var revision: UInt64?
    var disk: CodeDiskStamp?
}

/// What Replace will do: `query` replaced by `replacement` in `files` (path → its stamp at preview time).
struct CodeReplacePlan: Hashable, Sendable {
    let query: CodeQuery
    let replacement: String
    let files: [String: CodeFileStamp]
    /// The results were capped at 10,000 matches: the preview says so and Replace stays off (narrow the query first).
    var truncated = false

    /// The plan for the checked files only.
    func including(_ paths: Set<String>) -> CodeReplacePlan {
        CodeReplacePlan(query: query, replacement: replacement, files: files.filter { paths.contains($0.key) }, truncated: truncated)
    }
}

/// Why a project replace left a file alone (the report words each group its own way).
enum CodeSkipReason: String, Hashable, Sendable, CaseIterable {
    /// Edited, saved or otherwise changed since the preview (or changed too recently to have a stamp).
    case changed
    /// Read-only: its tab opened it so, or the engine refused it as read-only or not text.
    case readOnly
    /// Deleted or moved away since the preview.
    case gone
    /// The engine refused it for another reason.
    case failed

    /// The reason a refused replace stands for. The engine refuses a file it opens read-only (a line over 64 KiB) or
    /// not as text with the codes `readOnly` and `binary` (`CodeFailure.from`).
    static func of(_ error: Error) -> CodeSkipReason {
        switch error as? CodeFailure {
        case .readOnly?, .binary?: return .readOnly
        case .stale?, .diskChanged?: return .changed
        default: return .failed
        }
    }
}

/// What a project replace did: files changed, and files skipped, each skipped for a reason other than "changed since
/// the preview" listed in `reasons` (one not listed was changed).
struct CodeReplaceReport: Hashable, Sendable {
    var replaced: [String]
    var skipped: [String]
    var reasons: [String: CodeSkipReason] = [:]

    init(replaced: [String], skipped: [String], reasons: [String: CodeSkipReason] = [:]) {
        self.replaced = replaced
        self.skipped = skipped
        self.reasons = reasons.filter { $0.value != .changed }
    }

    /// The skipped files left alone for `reason`, in order.
    func skipped(_ reason: CodeSkipReason) -> [String] {
        skipped.filter { (reasons[$0] ?? .changed) == reason }
    }
}

/// A tab's file as project search sees it.
struct CodeOpenFile: Hashable, Sendable {
    let revision: UInt64
    let dirty: Bool
    /// False for a read-only tab: a replace never touches it.
    var editable = true
}

/// One line of the replace preview: before and after, with the matched (before) and replaced (after) UTF-16 ranges.
struct CodePreviewLine: Hashable, Sendable {
    let line: UInt32
    let before: String
    let after: String
    let beforeRanges: [NSRange]
    let afterRanges: [NSRange]
}

/// What project search needs from the engine (`CodeCoordinator`).
protocol CodeSearchBackend: Sendable {
    func search(_ query: CodeQuery, replacement: String?, in id: CodeProjectID) async -> AsyncThrowingStream<CodeSearchPage, Error>
    func cancelSearch(_ id: CodeProjectID) async
    func diskStamps(_ paths: [String], in id: CodeProjectID) async -> [String: CodeDiskStamp]
    /// Replaces in files no tab has open, skipping each whose disk stamp changed (checked right before writing).
    /// `openNow` tells whether a tab has the file open at its turn (it is then handled by the open-file rule).
    func replaceAll(_ query: CodeQuery, with replacement: String, files: [String: CodeDiskStamp],
                    in id: CodeProjectID, openNow: @escaping @Sendable (String) async -> CodeOpenFile?) async throws -> CodeReplaceReport
}

extension CodeCoordinator: CodeSearchBackend {}

/// What project search needs from the open project (`CodeWorkspaceModel`).
@MainActor
protocol CodeSearchHost: AnyObject {
    var projectID: CodeProjectID { get }
    /// Saves every dirty tab now (autosave's flush), so the files on disk are what the tabs show. A save that fails
    /// shows its notice on its tab; the search still runs.
    func flushForSearch() async
    /// Text tabs by path.
    var openFiles: [String: CodeOpenFile] { get }
    /// SE_REPLACE_ALL over open files, now: each is one undo step, and its tab takes the new revision.
    func replaceOpen(_ query: CodeQuery, with replacement: String, files: [String]) throws -> [CodeReplaced]
    /// Files replaced while no tab was known to have them: a tab that opened one meanwhile takes its buffer's revision.
    func reloadReplaced(_ paths: [String])
}

/// Project search and replace (⌘⇧F, Search in the Files tab). `run` flushes every dirty tab's autosave, then follows
/// the engine's search job (SE_SEARCH_START / POLL, off the main actor) and fills `results` with each batch as it
/// arrives; a newer `run` ends the stream still out (the job stops, SE_SEARCH_STOP) and drops its pages. `preview` stamps each file (its tab's revision, else its time and size on
/// disk), and `apply` passes only the files whose stamp still holds to SE_REPLACE_ALL: open files change as one undo
/// step in their tab, closed files on disk; the rest are listed as skipped. Android twin: code/core/CodeSearchModel.kt.
@MainActor @Observable
final class CodeSearchModel {
    var query = CodeQuery(pattern: "")
    var replacement = ""
    /// Include and exclude globs as typed (comma or space separated).
    var include = ""
    var exclude = ""
    /// The include and exclude fields show.
    var showsGlobs = false
    private(set) var results: [CodeFileMatches] = []
    private(set) var truncated = false
    private(set) var running = false
    /// A pattern the engine refused, or a search that failed: shown under the fields.
    private(set) var error: String?
    /// The phone shows Search instead of the workspace's tabs.
    var shown = false
    /// The replace preview shows (its files' checkboxes in `excluded`).
    var plan: CodeReplacePlan?
    var excluded: Set<String> = []
    /// The last replace's outcome.
    var report: CodeReplaceReport?
    /// A replace from the preview is running: the preview can't be left until it reports.
    private(set) var applying = false
    /// Bumped to put the keys in the search field.
    private(set) var focusRequest = 0

    var matchCount: Int { results.reduce(0) { $0 + $1.matches.count } }

    @ObservationIgnored private weak var host: CodeSearchHost?
    @ObservationIgnored private let backend: CodeSearchBackend
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Open tabs' revisions when the last search started (after its flush), and which were still dirty.
    @ObservationIgnored private var openAtSearch: [String: CodeOpenFile] = [:]
    @ObservationIgnored private var stamps: [String: CodeDiskStamp] = [:]
    /// The replacement the results' engine replacements were made with (regex previews).
    @ObservationIgnored private var resultsReplacement: String?
    /// The query the results came from, with the globs as typed then: preview and Replace use it.
    @ObservationIgnored private var resultsQuery: CodeQuery?
    @ObservationIgnored private var resultsGlobs = ("", "")
    @ObservationIgnored private var debounce: Task<Void, Never>?

    init(host: CodeSearchHost, backend: CodeSearchBackend) {
        self.host = host
        self.backend = backend
    }

    // MARK: Showing

    /// ⌘⇧F, Search: shows the screen and puts the keys in its field.
    func show() {
        shown = true
        focusRequest += 1
    }

    /// Leaves Search; refused while a replace runs (its report must show).
    func hide() {
        guard !applying else { return }
        shown = false
        plan = nil
    }

    /// Cancel, ‹ back to the results: refused while a replace runs.
    func cancelPreview() {
        guard !applying else { return }
        plan = nil
    }

    // MARK: Searching

    /// The query or an option changed: search again a moment after the last change.
    func changed() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.run()
        }
    }

    /// The results are for the query and globs shown, and nothing is waiting to search again.
    private var resultsCurrent: Bool {
        guard debounce == nil, !running, let resultsQuery else { return false }
        return resultsQuery.pattern == query.pattern && resultsQuery.regex == query.regex
            && resultsQuery.caseSensitive == query.caseSensitive && resultsQuery.wholeWord == query.wholeWord
            && resultsGlobs == (include, exclude)
    }

    /// The replacement changed: in regex mode the engine expands it per match, so the results are asked for again.
    func replacementChanged() {
        if query.regex, resultsReplacement != replacement { changed() }
    }

    /// Searches now: the dirty tabs are saved first, then the engine's pages fill `results`. A search still out is
    /// cancelled, and its pages never show.
    func run() {
        debounce?.cancel()
        debounce = nil
        generation += 1
        let current = generation
        let wasRunning = running
        task?.cancel()
        results = []
        truncated = false
        skipped = 0
        error = nil
        report = nil
        plan = nil
        query.include = Self.globs(include)
        query.exclude = Self.globs(exclude)
        guard let host, !query.pattern.isEmpty else {
            running = false
            if wasRunning, let host { let id = host.projectID; Task { await backend.cancelSearch(id) } }
            return
        }
        running = true
        let query = query
        resultsQuery = query
        resultsGlobs = (include, exclude)
        let replacement = query.regex ? replacement : nil
        let id = host.projectID
        task = Task { [weak self, backend] in
            if wasRunning { await backend.cancelSearch(id) }
            await self?.host?.flushForSearch()
            guard let self, current == self.generation else { return }
            self.openAtSearch = self.host?.openFiles ?? [:]
            self.stamps = [:]
            self.resultsReplacement = replacement
            do {
                for try await page in await backend.search(query, replacement: replacement, in: id) {
                    guard current == self.generation else { return }
                    self.append(page)
                }
            } catch {
                guard current == self.generation else { return }
                self.error = Self.message(for: error, regex: query.regex)
            }
            if current == self.generation { self.running = false }
        }
    }

    private func append(_ page: CodeSearchPage) {
        stamps.merge(page.stamps) { _, new in new }
        truncated = truncated || page.truncated
        skipped = max(skipped, page.skipped)
        for match in page.matches {
            if let last = results.indices.last, results[last].path == match.path {
                results[last].matches.append(match)
            } else {
                results.append(CodeFileMatches(path: match.path, matches: [match]))
            }
        }
    }

    /// Files the search didn't read because they are reached through a link (the engine's `skipped`).
    private(set) var skipped = 0
    /// The quiet line under the results when some files were skipped.
    var skippedNote: String? {
        skipped > 0 ? AppLocalized("Files skipped because they are reached through a link: \(skipped)") : nil
    }

    /// "4 results in 3 files", or the notice for a capped search.
    var summary: String {
        if truncated { return AppLocalized("Showing the first 10,000 matches") }
        return Self.counted(matchCount, files: results.count)
    }

    // MARK: Replacing

    /// The plan for replacing every result with `replacement`: each file stamped as the search found it.
    func preview(replacement: String) -> CodeReplacePlan {
        var files: [String: CodeFileStamp] = [:]
        for file in results {
            if let open = openAtSearch[file.path] {
                files[file.path] = open.dirty ? CodeFileStamp() : CodeFileStamp(revision: open.revision, disk: stamps[file.path])
            } else {
                files[file.path] = CodeFileStamp(disk: stamps[file.path])
            }
        }
        return CodeReplacePlan(query: resultsQuery ?? query, replacement: replacement, files: files, truncated: truncated)
    }

    /// Whether the preview can show what a replace by `replacement` puts in place (a regex's results carry the
    /// engine's own expansion of the replacement they were searched with).
    func canPreview(replacement: String) -> Bool {
        resultsCurrent && !results.isEmpty && (!query.regex || resultsReplacement == replacement)
    }

    /// The preview's lines for `path`: each line with matches, before and after.
    func previewLines(for path: String, replacement: String) -> [CodePreviewLine] {
        guard let file = results.first(where: { $0.path == path }) else { return [] }
        var lines: [CodePreviewLine] = []
        var index = 0
        let matches = file.matches
        while index < matches.count {
            let line = matches[index].line
            let before = matches[index].preview
            let utf16 = Array(before.utf16)
            var after: [UInt16] = []
            var beforeRanges: [NSRange] = [], afterRanges: [NSRange] = []
            var at = 0
            while index < matches.count, matches[index].line == line {
                let match = matches[index]
                let start = min(Int(match.start), utf16.count), end = min(Int(match.end), utf16.count)
                guard start >= at else { index += 1; continue }
                after += utf16[at..<start]
                let text = Array(((resultsQuery ?? query).regex ? match.replacement ?? replacement : replacement).utf16)
                beforeRanges.append(NSRange(location: start, length: end - start))
                afterRanges.append(NSRange(location: after.count, length: text.count))
                after += text
                at = end
                index += 1
            }
            after += utf16[at...]
            lines.append(CodePreviewLine(line: line, before: before, after: String(decoding: after, as: UTF16.self),
                                         beforeRanges: beforeRanges, afterRanges: afterRanges))
        }
        return lines
    }

    /// Replaces in the plan's files whose stamp still holds: a file a tab has open must keep the revision it had (or,
    /// opened since, be unsaved-free with the same file on disk); a closed one the same time and size. Open files
    /// change in their tabs as one undo step each; the others on disk. Everything else (edited, saved, deleted, read-only,
    /// or refused by the engine) is skipped and listed; one file never fails the others. Capped results are never
    /// replaced (`CodeFailure.limit`).
    func apply(_ plan: CodeReplacePlan) async throws -> CodeReplaceReport {
        guard let host else { throw CodeFailure.notOpen }
        guard !plan.truncated else { throw CodeFailure.limit }
        let id = host.projectID
        let paths = plan.files.keys.sorted()
        let disk = await backend.diskStamps(paths, in: id)
        // Open files: checked and replaced in one main-actor step, so no keystroke lands in between.
        let open = host.openFiles
        var skipped: [String: CodeSkipReason] = [:]
        var openPaths: [String] = []
        var closed: [String: CodeDiskStamp] = [:]
        for path in paths {
            let stamp = plan.files[path]!
            if let tab = open[path] {
                guard tab.editable else { skipped[path] = .readOnly; continue }
                let same = stamp.revision.map { $0 == tab.revision } ?? (!tab.dirty && stamp.disk != nil && disk[path] == stamp.disk)
                if same { openPaths.append(path) } else { skipped[path] = .changed }
            } else if let then = stamp.disk, disk[path] == then {
                closed[path] = then
            } else {
                skipped[path] = stamp.disk != nil && disk[path] == nil ? .gone : .changed
            }
        }
        var replaced: [String] = []
        // One file at a time: a file the engine refuses (not editable text, gone) is skipped, never the batch.
        for path in openPaths {
            do { replaced += try host.replaceOpen(plan.query, with: plan.replacement, files: [path]).map(\.path) }
            catch { skipped[path] = CodeSkipReason.of(error) }
        }
        if !closed.isEmpty {
            // The tabs are read on the main actor, right before each file's turn.
            let done = try await backend.replaceAll(plan.query, with: plan.replacement, files: closed, in: id) { @MainActor [weak host] path in
                host?.openFiles[path]
            }
            replaced += done.replaced
            for path in done.skipped { skipped[path] = done.reasons[path] ?? .changed }
            // A tab may have opened one of them meanwhile: it takes the replaced buffer.
            host.reloadReplaced(done.replaced)
        }
        let report = CodeReplaceReport(replaced: replaced.sorted(), skipped: skipped.keys.sorted(), reasons: skipped)
        self.report = report
        return report
    }

    /// Replace in the preview: applies the checked files, then searches again (the results moved on); the report shows.
    /// Nothing closes the preview while this runs (`applying`); the view starts it in its own task, which leaving the
    /// screen doesn't cancel.
    func applyPreview() async {
        guard let plan, !applying else { return }
        applying = true
        defer { applying = false }
        let checked = Set(plan.files.keys).subtracting(excluded)
        do {
            let report = try await apply(plan.including(checked))
            self.plan = nil
            run()
            self.report = report
        } catch {
            self.error = CodeFailure.message(for: error)
        }
    }

    /// Opens the preview for the current replacement.
    func openPreview() {
        excluded = []
        plan = preview(replacement: replacement)
    }

    // MARK: Plumbing

    /// "4 results in 3 files", each count with its own plural.
    static func counted(_ results: Int, files: Int) -> String {
        AppLocalized("\(AppLocalized("\(results) results")) in \(AppLocalized("\(files) code files"))")
    }

    static func globs(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
    }

    /// An engine refusal of the pattern reads as a bad pattern; anything else as a failed search.
    static func message(for error: Error, regex: Bool) -> String {
        if let bridge = error as? CodeNative.BridgeError, bridge.status == CodeNative.Status.invalid {
            // A bad include or exclude glob is `badGlob`; a bad regular expression `badPattern`.
            if bridge.code == "badGlob" { return AppLocalized("A file filter isn’t a valid pattern.") }
            return regex ? AppLocalized("That pattern isn’t a valid regular expression.")
                : AppLocalized("Code couldn’t search for that pattern.")
        }
        return AppLocalized("Code couldn’t search this project.")
    }
}
