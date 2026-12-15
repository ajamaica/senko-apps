package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.core.CodeBufferInfo
import com.usesenko.app.code.core.CodeCommandResult
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeOrigin
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeQuery
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeTextDiff
import com.usesenko.app.code.core.CodeTextEdit
import com.usesenko.app.code.senko.cards.CodeCardStore
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.core.codePathIsWithin
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.deleteEntryOrThrow
import com.usesenko.app.code.ui.engineCreated
import com.usesenko.app.code.ui.engineEdited
import com.usesenko.app.code.ui.engineSaved
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Code's `file_read`, `file_write`, `file_edit`, `file_search` and `file_delete`, through the project's engine session.
 * Reads see the live buffer (unsaved editor text included). A change is one SE_EDIT with origin `senko` (one undo step of
 * its own) at the revision just read, then a save; the tab holding the buffer follows through the workspace's hooks
 * (`engineEdited`, `engineSaved`, `engineCreated`, `deleteEntryOrThrow`). The agent opens buffers with
 * [CodeSession.openForAgent]/[CodeSession.releaseAgent], so it never closes one a tab holds. The engine's slow calls
 * (open, save, delete, search) run off the main thread; reading the buffer, matching and the edit run together on the
 * main thread, with the typing. Outputs and failures are English (the model reads them), failures starting with their
 * code. iOS twin: Code/Senko/CodeFileTools.swift.
 */
@MainThread
class CodeFileTools(private val tools: CodeAgentTools, private val host: CodeEditorHost, private val session: CodeSession) {
    private val workspace: CodeWorkspaceModel? get() = host.workspace
    private val hostRoot: File get() = host.project.hostRoot

    // l10n-ok: everything this class answers is model-only text.

    private fun fail(code: String, message: String) = CodeAgentTools.fail(code, message)
    private fun done(text: String) = EditorHostToolResult(text, true)

    private class Refused(val result: EditorHostToolResult) : Exception()

    // Paths

    private fun outside(raw: String): EditorHostToolResult {
        val root = host.project.guestRoot?.let { ", or absolute under $it" }.orEmpty()
        return fail("outside_project", "$raw is outside the project. Use a path relative to the project root$root.")
    }

    /** The project-relative path of the call's `path`, or [Refused] with the failure to answer. */
    private fun path(args: JSONObject, allowRoot: Boolean = false): String {
        val raw = args.string("path") ?: args.string("file_path")
        if (raw.isNullOrEmpty()) throw Refused(fail("invalid_args", "path is missing."))
        val rel = tools.relative(raw) ?: throw Refused(outside(raw))
        if (rel.isEmpty() && !allowRoot) throw Refused(fail("invalid_args", "$raw is the project folder, not a file."))
        // A link inside the project that leads out of it: refused here, and again by the engine.
        if (leavesProject(rel)) throw Refused(outside(raw))
        return rel
    }

    private fun hostFile(rel: String) = if (rel.isEmpty()) hostRoot else File(hostRoot, rel)

    private fun isLink(file: File) = Files.isSymbolicLink(file.toPath())
    private fun existsNoFollow(file: File) = Files.exists(file.toPath(), LinkOption.NOFOLLOW_LINKS)

    /**
     * Where the deepest existing part of [rel] really is (links resolved), relative to the root resolved the same way;
     * null when that is outside the project.
     */
    private fun resolvedRelative(rel: String): String? {
        val rootPath = hostRoot.absolutePath
        var probe = hostFile(rel)
        while (probe.absolutePath.length > rootPath.length && !existsNoFollow(probe)) probe = probe.parentFile ?: break
        val root = runCatching { hostRoot.canonicalPath }.getOrNull() ?: return null
        val real = runCatching { probe.canonicalPath }.getOrNull() ?: return null
        if (real == root) return ""
        return if (real.startsWith("$root/")) real.substring(root.length + 1) else null
    }

    /** [rel] goes out of the project through a link (to a folder or file outside it, or a dangling one). */
    fun leavesProject(rel: String): Boolean {
        val rootPath = hostRoot.absolutePath
        var probe = hostFile(rel)
        // A dangling link anywhere on the way: refused (it could be made to point anywhere).
        while (probe.absolutePath.length > rootPath.length) {
            if (isLink(probe) && !probe.exists()) return true
            probe = probe.parentFile ?: break
        }
        return resolvedRelative(rel) == null
    }

    /**
     * Whether [rel] is in a `.git` folder (or is one), by name (any case), or through a link inside the project that
     * leads there: hooks and config written there would run under commands that don't ask.
     */
    fun isGitInternal(rel: String): Boolean {
        val isGit = { path: String -> path.split('/').any { it.lowercase() == ".git" } }
        if (isGit(rel)) return true
        return resolvedRelative(rel)?.let(isGit) ?: false
    }

    private fun gitRefusal(rel: String) =
        fail("git_internal", "$rel is inside .git/. Senko's file tools don't change git's own files; use git commands.")

    private enum class Existing { NONE, FILE, FOLDER }

    private fun existing(rel: String): Existing {
        val file = hostFile(rel)
        return when {
            !file.exists() -> Existing.NONE
            file.isDirectory -> Existing.FOLDER
            else -> Existing.FILE
        }
    }

    // Engine errors

    private fun engineFailure(error: Throwable, rel: String): EditorHostToolResult = when {
        error is CodeFailureException -> when (error.failure) {
            CodeFailure.InvalidPath -> outside(rel)
            CodeFailure.ReadOnly -> fail("read_only", "$rel is read-only in the editor (too large, or a very long line).")
            CodeFailure.Binary -> fail("binary", "$rel is a binary file.")
            CodeFailure.Limit -> fail("limit", "the change is too large (a line over 64 KiB, or over 8 MiB of text). Split it up.")
            CodeFailure.DiskChanged -> fail("disk_changed", "$rel changed on disk since it was read. Read it again.")
            CodeFailure.NotOpen -> fail("file_changed_retry", "$rel was closed while Senko worked on it. Read it again.")
            CodeFailure.Busy -> fail("file_changed_retry", "$rel is being saved. Try again.")
            CodeFailure.NameTaken -> fail("invalid_args", "$rel already exists.")
            else -> fail("invalid_args", "the editor refused this (${error.failure.javaClass.simpleName}).")
        }
        error is CodeNative.BridgeException -> fail("invalid_args", "the editor refused this (${error.code ?: "status ${error.status}"}).")
        else -> fail("invalid_args", "the editor refused this (${error.javaClass.simpleName}).")
    }

    // Buffers

    /** Opens [rel] for the agent off the main thread (the same buffer a tab has, if one does). */
    private suspend fun openBuffer(rel: String): CodeBufferInfo {
        val session = session
        return runCatching { withContext(Dispatchers.IO) { session.openForAgent(rel) } }
            .getOrElse { if (it is CancellationException) throw it else throw Refused(engineFailure(it, rel)) }
    }

    /** Lets go of the agent's hold, also when the call was cancelled meanwhile. */
    private fun release(buffer: Long) = session.releaseAgent(buffer)

    /**
     * Saves a buffer Senko changed and lets the tab know. A file changed on disk meanwhile: Senko's change is taken back
     * (when nothing came after it), the folders are read again, and the answer says to read the file again.
     */
    private suspend fun save(buffer: Long, rel: String, after: CodeCommandResult): EditorHostToolResult? {
        val session = session
        if (com.usesenko.app.BuildConfig.DEBUG) tools.beforeSaveForTests?.invoke(buffer)
        val saved = runCatching { withContext(Dispatchers.IO) { session.save(buffer, force = false) } }
        saved.onSuccess { workspace?.engineSaved(buffer, it); return null }
        val failure = saved.exceptionOrNull()!!
        if (failure is CancellationException) throw failure
        if (failure is CodeFailureException && failure.failure == CodeFailure.DiskChanged) {
            var undone = false
            runCatching { session.undo(buffer, after.revision) }.onSuccess { back ->
                workspace?.engineEdited(buffer, back)
                undone = true
            }
            withContext(NonCancellable) { tools.rescan() }
            return fail("disk_changed", "$rel changed on disk since it was read, so " +
                if (undone) "nothing was written. Read it again." else "the change is in the editor but not saved. Read it again.")
        }
        return fail("save_failed", "the change is in the editor but couldn't be saved (${failure.javaClass.simpleName}). It is saved again later.")
    }

    // file_read

    suspend fun read(args: JSONObject): EditorHostToolResult = refusals {
        val rel = path(args)
        when (existing(rel)) {
            Existing.NONE -> return@refusals fail("not_found", "$rel doesn't exist.")
            Existing.FOLDER -> return@refusals fail("invalid_args", "$rel is a folder. Use file_search, or shell_execute ls.")
            Existing.FILE -> Unit
        }
        val opened = openBuffer(rel)
        try {
            val info = session.info(opened.buffer)
            if (info.kind == CodeFileKind.BINARY) return@refusals binaryPreview(rel, tools.token(rel, ""))
            val text = session.wholeText(info.buffer)
            val offset = maxOf(1, args.int("offset") ?: 1)
            val lines = args.int("lines")?.let { maxOf(1, it) }
            val limit = (args.int("max_length") ?: DEFAULT_READ_LENGTH).coerceIn(1, CodeReadWindow.CHARACTER_CEILING)
            val window = CodeReadWindow.make(text, offset, lines, limit, fromEnd = args.string("direction") == "tail")
            val header = window.header(rel, text.toByteArray(Charsets.UTF_8).size).dropLast(1) +
                " | revision=${tools.token(rel, text)} | kind=${kindName(info.kind)}]"
            done(header + "\n" + window.text)
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            engineFailure(failure, rel)
        } finally {
            release(opened.buffer)
        }
    }

    /** Today's hex preview of a binary file (its first 64 bytes, from disk). */
    private fun binaryPreview(rel: String, revision: Long): EditorHostToolResult {
        val file = hostFile(rel)
        val head = runCatching { file.inputStream().use { it.readNBytesCompat(64) } }.getOrDefault(ByteArray(0))
        return done("[$rel | ${file.length()} bytes | binary file | revision=$revision | kind=binary]\nHex preview: " +
            head.joinToString(" ") { "%02x".format(it) })
    }

    // file_edit

    suspend fun edit(args: JSONObject, cardId: String): EditorHostToolResult = refusals {
        val rel = path(args)
        val old = args.string("old_string")
        val replacement = args.string("new_string")
        if (old == null || replacement == null) return@refusals fail("invalid_args", "old_string and new_string are required.")
        if (old.isEmpty()) return@refusals fail("invalid_args", "old_string must not be empty. Use file_write to create or replace a file.")
        if (isGitInternal(rel)) return@refusals gitRefusal(rel)
        when (existing(rel)) {
            Existing.NONE -> return@refusals fail("not_found", "$rel doesn't exist. Use file_write to create it.")
            Existing.FOLDER -> return@refusals fail("invalid_args", "$rel is a folder.")
            Existing.FILE -> Unit
        }
        val all = args.bool("replace_all") ?: false
        val wanted = revision(args)
        val opened = openBuffer(rel)
        val buffer = opened.buffer
        try {
            // The pending rule first, then the revision and text it is worked out on, then the write at that revision:
            // typing in between makes the engine refuse it as stale, and it waits as a suggestion (never retried over the
            // typing). All on the main thread, with the typing.
            val waits = host.pending.shouldWait(rel)
            val info = session.info(buffer)
            refusal(info, rel)?.let { return@refusals it }
            val text = session.wholeText(buffer)
            val (ranges, fuzzy) = when (val found = CodeEditMatcher.locate(old, text)) {
                is CodeEditMatcher.Outcome.Exact -> found.ranges to false
                is CodeEditMatcher.Outcome.Folded -> found.ranges to true
                is CodeEditMatcher.Outcome.Missing ->
                    return@refusals fail("not_found", "old_string not found in $rel. Use file_read to see the file as it is now.\n\n" + found.hint)
            }
            if (ranges.size != 1 && !all) {
                return@refusals fail("invalid_args", "old_string matches ${ranges.size} places in $rel. Give more surrounding context to make it unique, or set replace_all.")
            }
            val index = CodeTextPositions(text)
            val edits = ranges.map { CodeTextEdit(index.position(it.first), index.position(it.last + 1), replacement) }
            val suggestion = CodePendingSuggestions.Pending(UUID.randomUUID().toString(), rel, cardId, info.revision, old, replacement,
                null, all, CodeAgentTools.digest(text))
            if (waits) return@refusals suggest(suggestion, rel, text, CodeTextEdits.apply(edits, text))
            if (wanted != null && (wanted !is Revision.Token || !tools.isCurrent(wanted.value, rel, text))) return@refusals stale(rel, text)
            if (com.usesenko.app.BuildConfig.DEBUG) tools.beforeApplyForTests?.invoke(buffer)
            val result = try {
                session.edit(buffer, info.revision, edits, CodeOrigin.SENKO)
            } catch (stale: CodeFailureException) {
                if (stale.failure != CodeFailure.Stale) throw stale
                // The person typed after the check: the edit waits for them; what they typed stays.
                val now = runCatching { session.wholeText(buffer) }.getOrDefault(text)
                return@refusals suggest(suggestion, rel, now, matched(old, replacement, all, now) ?: now)
            }
            // The token stands for the text Senko itself produced, taken now, on the main thread, before anything else can
            // change the buffer: typing during the save makes it stale.
            val after = session.wholeText(buffer)
            val produced = tools.token(rel, after)
            workspace?.engineEdited(buffer, result)
            // A running server's next report on this file is what lsp_diagnostics waits for (Phase 5 Task 10): marked
            // now, before the save suspends, so a report that comes during it isn't missed.
            workspace?.language?.senkoEdited(rel, info.language, result.revision)
            save(buffer, rel, result)?.let { return@refusals it }
            record(cardId, rel, text, after, result.revision, buffer)
            val count = ranges.size
            done("Edited $rel ($count replacement${if (count == 1) "" else "s"}) | revision=$produced" +
                if (fuzzy) " — fuzzy-matched: quotes/whitespace normalized" else "")
        } catch (failure: Exception) {
            if (failure is CancellationException || failure is Refused) throw failure
            engineFailure(failure, rel)
        } finally {
            release(buffer)
        }
    }

    /** Keeps [suggestion] waiting, with its card (the change it would make to [text]), and answers the model. */
    private suspend fun suggest(suggestion: CodePendingSuggestions.Pending, rel: String, text: String, proposed: String): EditorHostToolResult {
        val diff = diff(text, proposed, session)
        host.pending.add(suggestion)
        host.cards.update(suggestion.cardId, host.chatSessionId) {
            it.copy(diff = CodeDiffCard.of(rel, diff, revisionAfter = null, state = CodeDiffCard.State.PENDING, pendingId = suggestion.id))
        }
        return done("pending_suggestion: The user is editing $rel. Your change is waiting for them to accept or reject; don't repeat it.")
    }

    /** The diff card of an edit Senko made, and what its Undo needs while the buffer stays as Senko left it. */
    private suspend fun record(cardId: String, rel: String, before: String, after: String, revision: Long, buffer: Long) {
        val diff = diff(before, after, session)
        host.landed(cardId, CodeDiffCard.of(rel, diff, revision, CodeDiffCard.State.APPLIED),
            CodeCardStore.LiveEdit(session, buffer, CodeAgentTools.digest(after)))
    }

    /** Applies a waiting suggestion to the file as it is now (Accept): its diff card, accepted, or null (out of date: nothing written). */
    suspend fun apply(suggestion: CodePendingSuggestions.Pending): CodeDiffCard? {
        val rel = suggestion.path
        if (!tools.isWritable(rel) || existing(rel) != Existing.FILE) return null
        val opened = try { openBuffer(rel) } catch (refused: Refused) { return null }
        val buffer = opened.buffer
        try {
            val info = runCatching { session.info(buffer) }.getOrNull() ?: return null
            if (info.kind != CodeFileKind.TEXT) return null
            val text = runCatching { session.wholeText(buffer) }.getOrNull() ?: return null
            val old = suggestion.oldString
            val new = suggestion.newString
            val whole = suggestion.wholeText
            val target = when {
                old != null && new != null -> matched(old, new, suggestion.replaceAll, text)
                whole != null && suggestion.baseDigest == CodeAgentTools.digest(text) -> whole
                else -> null
            }
            if (target == null || target == text) return null
            val edits = CodeTextEdits.edits(text, target, session)
            // The text may have changed while the edits were worked out: then the engine refuses them (stale).
            val result = runCatching { session.edit(buffer, info.revision, edits, CodeOrigin.SENKO) }.getOrNull() ?: return null
            val after = runCatching { session.wholeText(buffer) }.getOrDefault(target)
            workspace?.engineEdited(buffer, result)
            // A save that found the file changed on disk took the change back: nothing was accepted (out of date).
            if (save(buffer, rel, result) != null && runCatching { session.wholeText(buffer) }.getOrNull() != after) return null
            val diff = diff(text, after, session)
            host.cards.setLive(suggestion.cardId, CodeCardStore.LiveEdit(session, buffer, CodeAgentTools.digest(after)))
            return CodeDiffCard.of(rel, diff, result.revision, CodeDiffCard.State.ACCEPTED)
        } finally {
            release(buffer)
        }
    }

    /**
     * The file's text isn't what the model's `revision` read (or the token is unknown): nothing is written, and a fresh
     * token for the text as it is now comes back.
     */
    private fun stale(rel: String, text: String) =
        fail("stale_revision", "$rel changed since that read; nothing was written. revision=${tools.token(rel, text)}. Read it again.")

    private fun refusal(info: CodeBufferInfo, rel: String): EditorHostToolResult? = when (info.kind) {
        CodeFileKind.TEXT -> null
        CodeFileKind.READ_ONLY -> engineFailure(CodeFailureException(CodeFailure.ReadOnly), rel)
        CodeFileKind.BINARY -> engineFailure(CodeFailureException(CodeFailure.Binary), rel)
    }

    // file_write

    suspend fun write(args: JSONObject, cardId: String): EditorHostToolResult = refusals {
        val rel = path(args)
        val content = args.string("content") ?: return@refusals fail("invalid_args", "content is required.")
        if (isGitInternal(rel)) return@refusals gitRefusal(rel)
        val append = args.bool("append") ?: false
        val wanted = revision(args)
        var created = false
        when (existing(rel)) {
            Existing.FOLDER -> return@refusals fail("invalid_args", "$rel is a folder.")
            Existing.NONE -> {
                // Missing folders, then the file, through the engine.
                val parts = rel.split('/')
                for (depth in 1 until parts.size) {
                    val folder = parts.take(depth).joinToString("/")
                    when (existing(folder)) {
                        Existing.FOLDER -> continue
                        Existing.FILE -> return@refusals fail("invalid_args", "$folder is a file, so $rel can't be made.")
                        Existing.NONE -> {
                            runCatching { withContext(Dispatchers.IO) { session.create(folder, dir = true) } }
                                .onFailure { if (it is CancellationException) throw it; return@refusals engineFailure(it, folder) }
                            workspace?.engineCreated(folder)
                        }
                    }
                }
                runCatching { withContext(Dispatchers.IO) { session.create(rel, dir = false) } }
                    .onFailure { if (it is CancellationException) throw it; return@refusals engineFailure(it, rel) }
                workspace?.engineCreated(rel)
                created = true
            }
            Existing.FILE -> Unit
        }
        val opened = openBuffer(rel)
        val buffer = opened.buffer
        try {
            // As in file_edit: the pending rule, then the revision, then the write at that revision.
            val waits = !created && host.pending.shouldWait(rel)
            val info = session.info(buffer)
            refusal(info, rel)?.let { return@refusals it }
            val text = session.wholeText(buffer)
            val end = CodeTextPositions(text).end
            if ((append || text.isEmpty()) && content.isEmpty() || (!append && text == content)) {
                return@refusals done("${if (created) "Created" else "Wrote"} $rel (${content.toByteArray(Charsets.UTF_8).size} bytes, unchanged) | revision=${tools.token(rel, text)}")
            }
            val proposed = if (append) text + content else content
            val suggestion = CodePendingSuggestions.Pending(UUID.randomUUID().toString(), rel, cardId, info.revision, null, null,
                proposed, false, CodeAgentTools.digest(text))
            if (waits) return@refusals suggest(suggestion, rel, text, proposed)
            if (!created && wanted != null && (wanted !is Revision.Token || !tools.isCurrent(wanted.value, rel, text))) return@refusals stale(rel, text)
            val edit = if (append) CodeTextEdit(end, end, content) else CodeTextEdit(CodePos(0, 0), end, content)
            if (com.usesenko.app.BuildConfig.DEBUG) tools.beforeApplyForTests?.invoke(buffer)
            val result = try {
                session.edit(buffer, info.revision, listOf(edit), CodeOrigin.SENKO)
            } catch (stale: CodeFailureException) {
                if (stale.failure != CodeFailure.Stale) throw stale
                // The person typed after the check: the whole text waits, shown against (and applying only to) the text as
                // it is now.
                val now = runCatching { session.wholeText(buffer) }.getOrDefault(text)
                val current = runCatching { session.info(buffer).revision }.getOrDefault(info.revision)
                val whole = if (append) now + content else content
                return@refusals suggest(suggestion.copy(baseRevision = current, wholeText = whole, baseDigest = CodeAgentTools.digest(now)), rel, now, whole)
            }
            // As for file_edit: the token is for the text Senko produced, before the save lets anything else in.
            val after = session.wholeText(buffer)
            val produced = tools.token(rel, after)
            workspace?.engineEdited(buffer, result)
            // A running server's next report on this file is what lsp_diagnostics waits for (Phase 5 Task 10): marked
            // now, before the save suspends, so a report that comes during it isn't missed.
            workspace?.language?.senkoEdited(rel, info.language, result.revision)
            save(buffer, rel, result)?.let { return@refusals it }
            record(cardId, rel, text, after, result.revision, buffer)
            val verb = if (created) "Created" else if (append) "Appended to" else "Wrote"
            done("$verb $rel (${content.toByteArray(Charsets.UTF_8).size} bytes) | revision=$produced")
        } catch (failure: Exception) {
            if (failure is CancellationException || failure is Refused) throw failure
            engineFailure(failure, rel)
        } finally {
            release(buffer)
        }
    }

    // file_search

    suspend fun search(args: JSONObject): EditorHostToolResult = refusals {
        val pattern = args.string("pattern")
        if (pattern.isNullOrEmpty()) return@refusals fail("invalid_args", "pattern is missing.")
        val globs = HashMap<String, List<String>>()
        for (key in listOf("include", "exclude")) {
            val found = ArrayList<String>()
            for (raw in list(args.opt(key))) {
                val glob = relativeGlob(raw) ?: return@refusals outside(raw)
                if (glob.isNotEmpty()) found += glob
            }
            globs[key] = found
        }
        val cap = (args.int("max_results") ?: DEFAULT_SEARCH_RESULTS).coerceIn(1, MAX_SEARCH_RESULTS)
        val query = CodeQuery(pattern, regex = args.bool("regex") ?: false, caseSensitive = args.bool("case_sensitive") ?: false,
            include = globs["include"].orEmpty(), exclude = globs["exclude"].orEmpty())
        val session = session
        // A Stop cancels this call: the loop sees it and stops its engine job.
        val outcome = withContext(Dispatchers.IO) {
            runCatching {
                val id = session.searchStart(query, replacement = null)
                try {
                    val matches = ArrayList<CodeSearchMatch>()
                    var truncated = false
                    var limited = 0
                    while (true) {
                        ensureActive()
                        val page = try {
                            session.searchPoll(id, 500).also { limited = 0 }
                        } catch (full: CodeFailureException) {
                            if (full.failure != CodeFailure.Limit) throw full
                            // No room for an answer right now: wait a little, and give up after a while.
                            limited += 1
                            if (limited > 50) { truncated = true; break }
                            delay(50)
                            continue
                        }
                        matches += page.matches
                        if (matches.size >= cap) { truncated = matches.size > cap || !page.done || page.truncated; break }
                        if (page.done) { truncated = page.truncated; break }
                        if (page.matches.isEmpty()) delay(20)
                    }
                    matches.take(cap) to truncated
                } finally {
                    session.searchStop(id)
                }
            }
        }
        val failure = outcome.exceptionOrNull()
        if (failure is CancellationException) throw failure
        if (failure != null) {
            if (failure is CodeNative.BridgeException && failure.code in setOf("badPattern", "badGlob")) {
                return@refusals fail("invalid_args", if (failure.code == "badPattern") "pattern isn't a valid expression." else "a glob isn't valid.")
            }
            return@refusals engineFailure(failure, pattern)
        }
        val (matches, truncated) = outcome.getOrThrow()
        if (matches.isEmpty()) return@refusals done("No matches for $pattern.")
        val lines = matches.map { "${it.path}:${it.line + 1}: ${it.preview}" }.toMutableList()
        if (truncated) lines += "truncated"
        done(lines.joinToString("\n"))
    }

    /** A glob relative to the project root: as given, or absolute under the guest root. Null when it names a place outside the project. */
    fun relativeGlob(glob: String): String? {
        if ('\u0000' in glob || glob.split('/').contains("..")) return null
        if (!glob.startsWith("/")) return glob
        return tools.relative(glob)
    }

    // file_delete

    suspend fun delete(args: JSONObject, toolUseId: String, cardId: String): EditorHostToolResult = refusals {
        val rel = path(args)
        if (isGitInternal(rel)) return@refusals gitRefusal(rel)
        if (existing(rel) == Existing.NONE) return@refusals fail("not_found", "$rel doesn't exist.")
        // The person's typing is never deleted: open edits are saved first, and what still can't be saved refuses,
        // before the question and again after Allow (they may have typed meanwhile).
        unsavedEdits(rel)?.let { return@refusals it }
        val allowed = tools.ask(CodeApprovalRequest(toolUseId, CodeApprovalRequest.Kind.DeleteFile(rel), rel, cardId = cardId))
        if (!allowed) return@refusals fail("authorization_denied", "The user declined deleting $rel. Don't try another way.")
        unsavedEdits(rel)?.let { return@refusals it }
        try {
            val workspace = workspace
            if (workspace != null) workspace.deleteEntryOrThrow(rel)
            else withContext(Dispatchers.IO) { session.delete(rel) }
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            return@refusals engineFailure(failure, rel)
        }
        done("Deleted $rel (moved to the project's trash).")
    }

    /**
     * Saves the open tabs, then the refusal when a tab at or under [rel] still has unsaved edits (a file changed on disk,
     * a save that failed) or a recovery copy of one exists there; null when nothing would be lost.
     */
    private suspend fun unsavedEdits(rel: String): EditorHostToolResult? {
        val workspace = workspace ?: return null
        runCatching { workspace.saveNow() }.onFailure { if (it is CancellationException) throw it }
        val dirty = workspace.tabs.any { it.dirty && codePathIsWithin(it.path, rel) }
        val recovered = !dirty && runCatching { workspace.coordinator.recoveries(workspace.project).keys.any { codePathIsWithin(it, rel) } }
            .onFailure { if (it is CancellationException) throw it }.getOrDefault(false)
        if (!dirty && !recovered) return null
        // l10n-ok: model-only tool result.
        return fail("unsaved_changes", "$rel has unsaved edits open in the editor; nothing was deleted. Ask the user to save or discard them first.")
    }

    // Arguments

    /** A `revision` argument: absent (no check), a token, or something that can't be one (always stale). */
    private sealed interface Revision {
        data class Token(val value: Long) : Revision
        data object Unreadable : Revision
    }

    private fun revision(args: JSONObject): Revision? {
        if (!args.has("revision") || args.isNull("revision")) return null
        return when (val value = args.opt("revision")) {
            is Number -> if (value.toDouble() == value.toLong().toDouble()) Revision.Token(value.toLong()) else Revision.Unreadable
            is String -> value.trim().toLongOrNull()?.let(Revision::Token) ?: Revision.Unreadable
            else -> Revision.Unreadable
        }
    }

    private inline fun refusals(body: () -> EditorHostToolResult): EditorHostToolResult = try {
        body()
    } catch (refused: Refused) {
        refused.result
    }

    companion object {
        /** `file_read`'s character budget when the model gives none (the built-in tool's default). */
        const val DEFAULT_READ_LENGTH = 15_000
        const val DEFAULT_SEARCH_RESULTS = 200
        const val MAX_SEARCH_RESULTS = 2_000

        /** [text] with [old] replaced by [new] (every match with [all], else the one match), or null when that isn't there. */
        fun matched(old: String, new: String, all: Boolean, text: String): String? {
            val ranges = when (val found = CodeEditMatcher.locate(old, text)) {
                is CodeEditMatcher.Outcome.Exact -> found.ranges
                is CodeEditMatcher.Outcome.Folded -> found.ranges
                is CodeEditMatcher.Outcome.Missing -> return null
            }
            if (ranges.size != 1 && !all) return null
            val index = CodeTextPositions(text)
            return CodeTextEdits.apply(ranges.map { CodeTextEdit(index.position(it.first), index.position(it.last + 1), new) }, text)
        }

        /** The engine's diff of the host's own before and after text, off the main thread; a cut-short one when it fails. */
        suspend fun diff(before: String, after: String, session: CodeSession): CodeTextDiff =
            withContext(Dispatchers.Default) { runCatching { session.textDiff(before, after) }.getOrNull() }
                ?: CodeTextDiff(emptyList(), 0, 0, truncated = true)

        fun kindName(kind: CodeFileKind) = when (kind) {
            CodeFileKind.TEXT -> "text"
            CodeFileKind.READ_ONLY -> "read-only"
            CodeFileKind.BINARY -> "binary"
        }

        /** A list argument: a JSON array of strings, or one comma-separated string. */
        fun list(value: Any?): List<String> = when (value) {
            is JSONArray -> (0 until value.length()).mapNotNull { value.opt(it) as? String }.map { it.trim() }.filter { it.isNotEmpty() }
            is String -> value.split(',').map { it.trim() }.filter { it.isNotEmpty() }
            else -> emptyList()
        }
    }
}

private fun JSONObject.string(key: String): String? = (opt(key) as? String)
private fun JSONObject.int(key: String): Int? = (opt(key) as? Number)?.toInt()
private fun JSONObject.bool(key: String): Boolean? = opt(key) as? Boolean

private fun java.io.InputStream.readNBytesCompat(count: Int): ByteArray {
    val out = ByteArray(count)
    var read = 0
    while (read < count) {
        val n = read(out, read, count - read)
        if (n < 0) break
        read += n
    }
    return out.copyOf(read)
}

/** Positions in a buffer's text (lines joined by "\n") as the engine counts them: line, and UTF-16 column. */
class CodeTextPositions(private val text: String) {
    /** UTF-16 offset where each line starts. */
    private val starts: IntArray = run {
        val found = ArrayList<Int>().apply { add(0) }
        for (i in text.indices) if (text[i] == '\n') found += i + 1
        found.toIntArray()
    }

    fun position(offset: Int): CodePos {
        var low = 0
        var high = starts.size - 1
        while (low < high) {
            val mid = (low + high + 1) / 2
            if (starts[mid] <= offset) low = mid else high = mid - 1
        }
        return CodePos(low, offset - starts[low])
    }

    /** Just past the last character. */
    val end: CodePos get() = position(text.length)

    /** The UTF-16 offset of [pos] (clamped to its line and the text). */
    fun offset(pos: CodePos): Int {
        val line = pos.line.coerceIn(0, starts.size - 1)
        val lineEnd = if (line + 1 < starts.size) starts[line + 1] - 1 else text.length
        return minOf(starts[line] + pos.col.coerceAtLeast(0), lineEnd)
    }
}

/**
 * The part of a text file `file_read` returns: a line window (from an offset, or the last lines), then cut to a character
 * budget on whole lines. iOS twin: FileReadWindow (Agent/Chat/FileToolText.swift).
 */
data class CodeReadWindow(
    val firstLine: Int,
    val lastLine: Int,
    val totalLines: Int,
    val text: String,
    val cutAt: Int?,
    val nextOffset: Int?,
) {
    /** "[<path> | <bytes> bytes | <n> lines | showing lines a-b of n …]" */
    fun header(path: String, bytes: Int): String {
        var parts = "[$path | $bytes bytes | $totalLines lines | showing lines $firstLine-$lastLine of $totalLines"
        if (cutAt != null) parts += " | truncated at $cutAt chars, " + (nextOffset?.let { "next_offset=$it" } ?: "retry with a smaller lines value")
        return "$parts]"
    }

    companion object {
        /** Reads past this many characters are refused whatever the model asks for (the built-in tool's ceiling). */
        const val CHARACTER_CEILING = 80_000

        /** [offset] is 1-based; [lineLimit] null means every line from there on. */
        fun make(text: String, offset: Int, lineLimit: Int?, maxLength: Int, fromEnd: Boolean): CodeReadWindow {
            val lines = text.split("\n")
            val total = lines.size
            val first: Int
            val until: Int
            if (fromEnd) {
                first = total - minOf(lineLimit ?: total, total)
                until = total
            } else {
                first = minOf(offset - 1, total)
                until = first + minOf(lineLimit ?: (total - first), total - first)
            }
            val window = lines.subList(first, until).joinToString("\n")
            if (window.length <= maxLength) return CodeReadWindow(first + 1, until, total, window, null, null)
            if (fromEnd) {
                // Keep the end; drop a partial first line unless only its newline is left.
                var kept = window.takeLast(maxLength)
                val newline = kept.indexOf('\n')
                if (newline >= 0 && newline < kept.length - 1) kept = kept.substring(newline + 1)
                return CodeReadWindow(until - kept.split("\n").size + 1, until, total, kept, maxLength, null)
            }
            // Keep the start, backed off to the last whole line.
            var kept = window.take(maxLength)
            val newline = kept.lastIndexOf('\n')
            if (newline >= 0) kept = kept.substring(0, newline)
            val last = first + kept.split("\n").size
            return CodeReadWindow(first + 1, last, total, kept, maxLength, if (last < total) last + 1 else null)
        }
    }
}

/**
 * Where `file_edit`'s old_string sits in a file: exact matches first, else matches after folding the differences models
 * introduce when they retype text (curly quotes, trailing spaces, runs of inner spaces). Ranges are UTF-16 index ranges
 * of the file's original text (inclusive `first..last`), so replacements always apply to its original characters. A port
 * of iOS FileEditMatcher (Agent/Chat/FileToolText.swift) with the same results on the shared cases.
 */
object CodeEditMatcher {
    sealed interface Outcome {
        data class Exact(val ranges: List<IntRange>) : Outcome
        data class Folded(val ranges: List<IntRange>) : Outcome
        data class Missing(val hint: String) : Outcome
    }

    fun locate(needle: String, text: String): Outcome {
        val exact = occurrences(needle, text)
        if (exact.isNotEmpty()) return Outcome.Exact(exact)
        val (folded, origins) = fold(text)
        val wanted = fold(needle).first
        val hits = occurrences(wanted, folded)
        if (hits.isEmpty()) return Outcome.Missing(missHint(text, folded, wanted))
        return Outcome.Folded(hits.mapNotNull { hit ->
            if (hit.first >= origins.size) null else origins[hit.first]..origins[hit.last]
        })
    }

    /** Non-overlapping matches, left to right; none for an empty needle. */
    fun occurrences(needle: String, text: String): List<IntRange> {
        if (needle.isEmpty()) return emptyList()
        val found = ArrayList<IntRange>()
        var from = 0
        while (from < text.length) {
            val at = text.indexOf(needle, from)
            if (at < 0) break
            found += at until at + needle.length
            from = at + needle.length
        }
        return found
    }

    /**
     * Folded text plus, for each of its characters, where it came from. Curly quotes become straight; trailing spaces on
     * a line go; a run of spaces inside a line becomes one. Leading indentation, tabs and line breaks are kept so
     * indentation-sensitive files still match.
     */
    fun fold(source: String): Pair<String, IntArray> {
        val text = StringBuilder()
        val origins = ArrayList<Int>()
        var lineStart = true
        var i = 0
        while (i < source.length) {
            val character = source[i]
            if (character != ' ') {
                text.append(straightened(character))
                origins += i
                lineStart = character == '\n'
                i += 1
                continue
            }
            var runEnd = i
            while (runEnd < source.length && source[runEnd] == ' ') runEnd += 1
            if (runEnd < source.length && source[runEnd] != '\n') {
                for (k in if (lineStart) i until runEnd else i until i + 1) {
                    text.append(' ')
                    origins += k
                }
                lineStart = false
            }
            i = runEnd
        }
        return text.toString() to origins.toIntArray()
    }

    private fun straightened(character: Char): Char = when (character) {
        '“', '”' -> '"'
        '‘', '’' -> '\''
        else -> character
    }

    /**
     * What `file_edit` shows on a miss: ±10 numbered lines around where the first 60 folded characters of old_string
     * appear, else the first 20 lines.
     */
    fun missHint(text: String, folded: String, foldedNeedle: String): String {
        val lines = text.split("\n")
        val probe = foldedNeedle.take(60)
        val hit = if (probe.isEmpty()) -1 else folded.indexOf(probe)
        if (hit < 0) return "First 20 lines:\n" + numbered(lines, 0, minOf(lines.size, 20))
        // Folding keeps every line break, so the line number carries over to the original.
        val line = folded.substring(0, hit).count { it == '\n' }
        val from = maxOf(0, line - 10)
        val to = minOf(lines.size, line + 11)
        // l10n-ok: model-only tool text.
        return "Closest match in file (lines ${from + 1}–$to, normalized old_string anchor at line ${line + 1}):\n" +
            numbered(lines, from, to) +
            "\n\nNote: file may use smart quotes (“”‘’), tabs, or trailing whitespace your old_string omits. Re-read the file and copy the exact bytes."
    }

    private fun numbered(lines: List<String>, from: Int, to: Int): String =
        (from until to).joinToString("\n") { "${it + 1}: ${lines[it]}" }
}
