package com.usesenko.app.code.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** One file's matches in project search, in line order. */
data class CodeFileMatches(val path: String, val matches: List<CodeSearchMatch>) {
    val name: String get() = path.substringAfterLast('/')
    val folder: String get() = path.substringBeforeLast('/', "")
}

/**
 * A file as the replace preview saw it: its tab's revision when a tab had it open (and saved), its time and size on disk
 * when the search read it. A file a tab still had unsaved after the search's flush has neither, so it is skipped.
 */
data class CodeFileStamp(val revision: Long? = null, val disk: CodeDiskStamp? = null)

/** What Replace will do: [query] replaced by [replacement] in [files] (path → its stamp at preview time). */
data class CodeReplacePlan(
    val query: CodeQuery,
    val replacement: String,
    val files: Map<String, CodeFileStamp>,
    /** The results were capped at 10,000 matches: the preview says so and Replace stays off (narrow the query first). */
    val truncated: Boolean = false,
) {
    /** The plan for the checked files only. */
    fun including(paths: Set<String>) = copy(files = files.filterKeys { it in paths })
}

/** Why a project replace left a file alone (the report words each group its own way). */
enum class CodeSkipReason {
    /** Edited, saved or otherwise changed since the preview (or changed too recently to have a stamp). */
    CHANGED,
    /** Read-only: its tab opened it so, or the engine refused it as read-only or not text. */
    READ_ONLY,
    /** Deleted or moved away since the preview. */
    GONE,
    /** The engine refused it for another reason. */
    FAILED;

    companion object {
        /**
         * The reason a refused replace stands for. The engine refuses a file it opens read-only (a line over 64 KiB) or
         * not as text with the codes `readOnly` or `binary` ([CodeFailure.from]).
         */
        fun of(failure: Exception): CodeSkipReason {
            return when ((failure as? CodeFailureException)?.failure) {
                CodeFailure.ReadOnly, CodeFailure.Binary -> READ_ONLY
                CodeFailure.Stale, CodeFailure.DiskChanged -> CHANGED
                else -> FAILED
            }
        }
    }
}

/**
 * What a project replace did: files changed, and files skipped, each skipped for a reason other than "changed since the
 * preview" listed in [reasons] (one not listed was changed).
 */
class CodeReplaceReport(val replaced: List<String>, val skipped: List<String>, reasons: Map<String, CodeSkipReason> = emptyMap()) {
    val reasons: Map<String, CodeSkipReason> = reasons.filterValues { it != CodeSkipReason.CHANGED }

    override fun equals(other: Any?) = other is CodeReplaceReport && other.replaced == replaced && other.skipped == skipped && other.reasons == reasons
    override fun hashCode() = (replaced.hashCode() * 31 + skipped.hashCode()) * 31 + reasons.hashCode()
    override fun toString() = "CodeReplaceReport(replaced=$replaced, skipped=$skipped, reasons=$reasons)"

    /** The skipped files left alone for [reason], in order. */
    fun skipped(reason: CodeSkipReason): List<String> = skipped.filter { (reasons[it] ?: CodeSkipReason.CHANGED) == reason }
}

/** A tab's file as project search sees it; [editable] is false for a read-only tab (a replace never touches it). */
data class CodeOpenFile(val revision: Long, val dirty: Boolean, val editable: Boolean = true)

/** One line of the replace preview: before and after, with the matched (before) and replaced (after) UTF-16 ranges. */
data class CodePreviewLine(val line: Int, val before: String, val after: String, val beforeRanges: List<IntRange>, val afterRanges: List<IntRange>)

/** Why a search shows an error under its fields. */
enum class CodeSearchError { BAD_PATTERN, BAD_FILTER, FAILED }

/** What project search needs from the engine ([CodeCoordinator]). */
interface CodeSearchBackend {
    fun search(query: CodeQuery, replacement: String?, project: CodeProjectId): Flow<CodeSearchPage>
    suspend fun cancelSearch(project: CodeProjectId)
    suspend fun diskStamps(paths: List<String>, project: CodeProjectId): Map<String, CodeDiskStamp>
    /** Replaces in files no tab has open, skipping each whose disk stamp changed (checked right before writing). */
    /** [openNow] tells whether a tab has the file open at its turn (it is then handled by the open-file rule). */
    suspend fun replaceAll(query: CodeQuery, replacement: String, files: Map<String, CodeDiskStamp>, project: CodeProjectId,
                           openNow: suspend (String) -> CodeOpenFile?): CodeReplaceReport
}

/** What project search needs from the open project (the workspace model). Main thread. */
interface CodeSearchHost {
    val project: CodeProjectId
    /**
     * Saves every dirty tab now (autosave's flush), so the files on disk are what the tabs show. A save that fails shows
     * its notice on its tab; the search still runs.
     */
    suspend fun flushForSearch()
    /** Tabs by path. */
    val openFiles: Map<String, CodeOpenFile>
    /** SE_REPLACE_ALL over open files, now: each is one undo step, and its tab takes the new revision. */
    fun replaceOpen(query: CodeQuery, replacement: String, files: List<String>): List<CodeReplaced>
    /** Files replaced while no tab was known to have them: a tab that opened one meanwhile takes its buffer's revision. */
    fun reloadReplaced(paths: List<String>)
}

/**
 * Project search and replace (Ctrl+Shift+F, Search in the Files tab). [run] flushes every dirty tab's autosave, then
 * asks the engine (its streaming search job, off the main thread) and fills [results] as each poll's matches come in;
 * a newer [run] cancels the search still out (its job stops with it) and drops its pages. [preview] stamps each file (its tab's revision, else its time and
 * size on disk), and [apply] passes only the files whose stamp still holds to SE_REPLACE_ALL: open files change as one
 * undo step in their tab, closed files on disk; the rest are listed as skipped. Main thread; [scope] is the
 * workspace's. iOS twin: Code/Core/CodeSearchModel.swift.
 */
class CodeSearchModel(private val host: CodeSearchHost, private val backend: CodeSearchBackend, private val scope: CoroutineScope) {
    var query by mutableStateOf(CodeQuery(""))
    var replacement by mutableStateOf("")
    /** Include and exclude globs as typed (comma or space separated). */
    var include by mutableStateOf("")
    var exclude by mutableStateOf("")
    /** The include and exclude fields show. */
    var showsGlobs by mutableStateOf(false)
    var results by mutableStateOf(emptyList<CodeFileMatches>())
        private set
    var truncated by mutableStateOf(false)
        private set
    /** Files the search didn't read because they are reached through a link (the engine's `skipped`, last page). */
    var skipped by mutableStateOf(0)
        private set
    var running by mutableStateOf(false)
        private set
    var error by mutableStateOf<CodeSearchError?>(null)
        private set
    /** The phone shows Search instead of the workspace's tabs. */
    var shown by mutableStateOf(false)
    /** The replace preview shows (its files' checkboxes in [excluded]). */
    var plan by mutableStateOf<CodeReplacePlan?>(null)
    var excluded by mutableStateOf(emptySet<String>())
    /** The last replace's outcome. */
    var report by mutableStateOf<CodeReplaceReport?>(null)
    /** A replace from the preview is running: the preview can't be left until it reports. */
    var applying by mutableStateOf(false)
        private set
    /** Bumped to put the keys in the search field. */
    var focusRequest by mutableIntStateOf(0)
        private set

    val matchCount: Int get() = results.sumOf { it.matches.size }

    private var generation = 0
    private var job: Job? = null
    private var debounce: Job? = null
    /** Open tabs when the last search started (after its flush). */
    private var openAtSearch: Map<String, CodeOpenFile> = emptyMap()
    private var stamps: Map<String, CodeDiskStamp> = emptyMap()
    /** The replacement the results' engine replacements were made with (regex previews). */
    private var resultsReplacement: String? = null
    /** The query the results came from, with the globs as typed then: preview and Replace use it. */
    private var resultsQuery: CodeQuery? = null
    private var resultsGlobs = "" to ""

    // Showing

    /** Ctrl+Shift+F, Search: shows the screen and puts the keys in its field. */
    fun show() {
        shown = true
        focusRequest += 1
    }

    /** Leaves Search; refused while a replace runs (its report must show). */
    fun hide() {
        if (applying) return
        shown = false
        plan = null
    }

    /** Cancel, ‹ back to the results: refused while a replace runs. */
    fun cancelPreview() {
        if (!applying) plan = null
    }

    // Searching

    /** The query or an option changed: search again a moment after the last change. */
    fun changed() {
        debounce?.cancel()
        debounce = scope.launch {
            delay(250)
            debounce = null
            run()
        }
    }

    /** The results are for the query and globs shown, and nothing is waiting to search again. */
    private val resultsCurrent: Boolean
        get() {
            val then = resultsQuery ?: return false
            return debounce == null && !running && then.pattern == query.pattern && then.regex == query.regex &&
                then.caseSensitive == query.caseSensitive && then.wholeWord == query.wholeWord && resultsGlobs == (include to exclude)
        }

    /** The replacement changed: in regex mode the engine expands it per match, so the results are asked for again. */
    fun replacementChanged() {
        if (query.regex && resultsReplacement != replacement) changed()
    }

    /** Searches now: dirty tabs are saved first, then the engine's pages fill [results]. A search still out is cancelled. */
    fun run() {
        debounce?.cancel()
        debounce = null
        val current = ++generation
        val wasRunning = running
        job?.cancel()
        results = emptyList()
        truncated = false
        skipped = 0
        error = null
        report = null
        plan = null
        query = query.copy(include = globs(include), exclude = globs(exclude))
        val project = host.project
        if (query.pattern.isEmpty()) {
            running = false
            if (wasRunning) scope.launch { backend.cancelSearch(project) }
            return
        }
        running = true
        val request = query
        resultsQuery = request
        resultsGlobs = include to exclude
        val withReplacement = if (request.regex) replacement else null
        job = scope.launch {
            if (wasRunning) backend.cancelSearch(project)
            host.flushForSearch()
            if (current != generation) return@launch
            openAtSearch = host.openFiles
            stamps = emptyMap()
            resultsReplacement = withReplacement
            try {
                backend.search(request, withReplacement, project).collect { page ->
                    if (current == generation) append(page)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                if (current == generation) error = errorOf(failure)
            }
            if (current == generation) running = false
        }
    }

    /** Stops the search that is out (its pages are dropped). */
    fun cancel() {
        if (!running) return
        generation += 1
        job?.cancel()
        running = false
        val project = host.project
        scope.launch { backend.cancelSearch(project) }
    }

    /** One page: its matches grouped by file in one pass, then published once (a page can hold 500 matches of one file). */
    private fun append(page: CodeSearchPage) {
        stamps = stamps + page.stamps
        truncated = truncated || page.truncated
        skipped = maxOf(skipped, page.skipped)
        val groups = ArrayList<Pair<String, ArrayList<CodeSearchMatch>>>()
        for (match in page.matches) {
            val last = groups.lastOrNull()
            if (last != null && last.first == match.path) last.second += match else groups += match.path to arrayListOf(match)
        }
        if (groups.isEmpty()) return
        val next = ArrayList<CodeFileMatches>(results.size + groups.size)
        next += results
        for ((path, matches) in groups) {
            val last = next.lastOrNull()
            if (last != null && last.path == path) next[next.lastIndex] = last.copy(matches = last.matches + matches)
            else next += CodeFileMatches(path, matches)
        }
        results = next
    }

    // Replacing

    /** The plan for replacing every result with [replacement]: each file stamped as the search found it. */
    fun preview(replacement: String): CodeReplacePlan = CodeReplacePlan(resultsQuery ?: query, replacement, results.associate { file ->
        val open = openAtSearch[file.path]
        file.path to when {
            open == null -> CodeFileStamp(disk = stamps[file.path])
            open.dirty -> CodeFileStamp()
            else -> CodeFileStamp(revision = open.revision, disk = stamps[file.path])
        }
    }, truncated)

    /** Whether the preview can show what a replace by [replacement] puts in place (a regex's results carry the engine's expansion). */
    fun canPreview(replacement: String): Boolean = resultsCurrent && results.isNotEmpty() && (!query.regex || resultsReplacement == replacement)

    /** The preview's lines for [path]: each line with matches, before and after. */
    fun previewLines(path: String, replacement: String): List<CodePreviewLine> {
        val matches = results.firstOrNull { it.path == path }?.matches ?: return emptyList()
        val lines = mutableListOf<CodePreviewLine>()
        var index = 0
        while (index < matches.size) {
            val line = matches[index].line
            val before = matches[index].preview
            val after = StringBuilder()
            val beforeRanges = mutableListOf<IntRange>()
            val afterRanges = mutableListOf<IntRange>()
            var at = 0
            while (index < matches.size && matches[index].line == line) {
                val match = matches[index++]
                val start = match.start.coerceAtMost(before.length)
                val end = match.end.coerceIn(start, before.length)
                if (start < at) continue
                after.append(before, at, start)
                val text = if ((resultsQuery ?: query).regex) match.replacement ?: replacement else replacement
                beforeRanges += start until end
                afterRanges += after.length until after.length + text.length
                after.append(text)
                at = end
            }
            after.append(before, at, before.length)
            lines += CodePreviewLine(line, before, after.toString(), beforeRanges, afterRanges)
        }
        return lines
    }

    /**
     * Replaces in the plan's files whose stamp still holds: a file a tab has open must keep the revision it had (or,
     * opened since, have no unsaved edits and the same file on disk); a closed one the same time and size. Open files
     * change in their tabs as one undo step each; the others on disk. Everything else is skipped and listed.
     */
    suspend fun apply(plan: CodeReplacePlan): CodeReplaceReport {
        if (plan.truncated) codeFail(CodeFailure.Limit)
        val project = host.project
        val paths = plan.files.keys.sorted()
        val disk = backend.diskStamps(paths, project)
        // Open files: checked and replaced in one main-thread step, so no keystroke lands in between.
        val open = host.openFiles
        val skipped = mutableMapOf<String, CodeSkipReason>()
        val openPaths = mutableListOf<String>()
        val closed = mutableMapOf<String, CodeDiskStamp>()
        for (path in paths) {
            val stamp = plan.files.getValue(path)
            val tab = open[path]
            when {
                tab != null && !tab.editable -> skipped[path] = CodeSkipReason.READ_ONLY
                tab != null -> {
                    val same = stamp.revision?.let { it == tab.revision } ?: (!tab.dirty && stamp.disk != null && disk[path] == stamp.disk)
                    if (same) openPaths += path else skipped[path] = CodeSkipReason.CHANGED
                }
                stamp.disk != null && disk[path] == stamp.disk -> closed[path] = stamp.disk
                else -> skipped[path] = if (stamp.disk != null && disk[path] == null) CodeSkipReason.GONE else CodeSkipReason.CHANGED
            }
        }
        val replaced = mutableListOf<String>()
        // One file at a time: a file the engine refuses (not editable text, gone) is skipped, never the batch.
        for (path in openPaths) {
            try {
                replaced += host.replaceOpen(plan.query, plan.replacement, listOf(path)).map { it.path }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (refused: Exception) {
                skipped[path] = CodeSkipReason.of(refused)
            }
        }
        if (closed.isNotEmpty()) {
            // The tabs are read on the model's own thread, right before each file's turn.
            val main = scope.coroutineContext.minusKey(Job)
            val done = backend.replaceAll(plan.query, plan.replacement, closed, project) { path -> withContext(main) { host.openFiles[path] } }
            replaced += done.replaced
            for (path in done.skipped) skipped[path] = done.reasons[path] ?: CodeSkipReason.CHANGED
            // A tab may have opened one of them meanwhile: it takes the replaced buffer.
            host.reloadReplaced(done.replaced)
        }
        return CodeReplaceReport(replaced.sorted(), skipped.keys.sorted(), skipped).also { report = it }
    }

    /** Opens the preview for the current replacement. */
    fun openPreview() {
        excluded = emptySet()
        plan = preview(replacement)
    }

    /** Replace in the preview: applies the checked files, then searches again (the results moved on); the report shows. */
    /**
     * Replace in the preview: applies the checked files in the model's scope (leaving the screen never cuts it short),
     * then searches again (the results moved on); the report shows. Nothing closes the preview meanwhile ([applying]).
     */
    fun applyPreview(): Job? {
        val plan = plan ?: return null
        if (applying) return null
        applying = true
        return scope.launch {
            try {
                val report = apply(plan.including(plan.files.keys - excluded))
                applying = false
                this@CodeSearchModel.plan = null
                run()
                this@CodeSearchModel.report = report
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                error = CodeSearchError.FAILED
            } finally {
                applying = false
            }
        }
    }

    companion object {
        fun globs(text: String): List<String> = text.split(',', ' ', '\t', '\n').filter { it.isNotBlank() }

        /** An engine refusal of the pattern (`badPattern`) or a filter (`badGlob`); anything else is a failed search. */
        fun errorOf(failure: Throwable): CodeSearchError {
            val bridge = failure as? CodeNative.BridgeException ?: return CodeSearchError.FAILED
            return when (bridge.code) {
                "badGlob" -> CodeSearchError.BAD_FILTER
                "badPattern" -> CodeSearchError.BAD_PATTERN
                else -> CodeSearchError.FAILED
            }
        }
    }
}

/**
 * A project replace's closed-file step, one file at a time: at each file's turn, a tab that now has it open with unsaved
 * edits (or read-only) skips it; then its disk stamp is read right before its write and must still equal [files]'s; then
 * [replace] runs. A file whose replace fails in any way (refused, gone, an unreadable answer) is skipped and listed, and
 * the others still go. The coordinator's loop; pure so it can be tested without the engine.
 */
suspend fun codeReplaceEach(
    files: Map<String, CodeDiskStamp>,
    stamp: (String) -> CodeDiskStamp?,
    openNow: suspend (String) -> CodeOpenFile?,
    replace: (String) -> List<CodeReplaced>,
): CodeReplaceReport {
    val replaced = mutableListOf<String>()
    val skipped = mutableMapOf<String, CodeSkipReason>()
    for (path in files.keys.sorted()) {
        val tab = openNow(path)
        if (tab != null && (tab.dirty || !tab.editable)) {
            skipped[path] = if (tab.editable) CodeSkipReason.CHANGED else CodeSkipReason.READ_ONLY
            continue
        }
        val now = stamp(path)
        if (now != files[path]) { skipped[path] = if (now == null) CodeSkipReason.GONE else CodeSkipReason.CHANGED; continue }
        try {
            replaced += replace(path).map { it.path }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            skipped[path] = CodeSkipReason.of(failure)
        }
    }
    return CodeReplaceReport(replaced.sorted(), skipped.keys.sorted(), skipped)
}
