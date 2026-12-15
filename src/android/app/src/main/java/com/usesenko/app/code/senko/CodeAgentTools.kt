package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.core.CodeChange
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.senko.cards.CodeApprovalCard
import com.usesenko.app.code.senko.cards.CodeCommandCard
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.ui.engineSaved
import com.usesenko.app.ui.chat.CodePlainOutput
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorShellPolicy
import java.io.File
import java.lang.ref.WeakReference
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * A Code project's tools for its Senko chat, and its hold on `shell_execute`. The project's host ([CodeEditorHost])
 * lists [DEFINITIONS] and replaces the chat's own `file_read`, `file_write` and `file_edit` with Code's (same names, plus
 * an optional `revision`), so every file change goes through the project's engine session ([CodeFileTools]): unsaved
 * editor text is what Senko reads, each change is one undo step, and open tabs follow. `file_search` and `file_delete`
 * are Code's own. Paths are relative to the project root, or absolute under its guest root; anything else, and any write
 * under `.git/`, is refused before the engine (whose own confinement is the second check). The shell runs in a fresh
 * /bin/sh in the project root with no GitHub credentials (ShellScope.CodeProject), after the classifier and, when it
 * finds a risk, the person's yes ([CodeApprovalBroker]). Main thread. iOS twin: Code/Senko/CodeAgentTools.swift.
 */
@MainThread
class CodeAgentTools(
    host: CodeEditorHost,
    clock: CodeApprovalClock = CodeApprovalClock.SYSTEM,
    val settings: CodeProjectSettingsStore? = null,
) {
    private val hostRef = WeakReference(host)
    val host: CodeEditorHost? get() = hostRef.get()
    val broker = CodeApprovalBroker(clock)
    val project: CodeProject = host.project

    /** What the last rescan after a shell command found. */
    var lastRescan: List<CodeChange> = emptyList()
        private set

    /** Tests only: runs on the main thread after Senko's edit is applied and before its save (the person typing then). */
    var beforeSaveForTests: (suspend (buffer: Long) -> Unit)? = null

    /** Tests only: runs on the main thread between Senko's check of the file and its write (the person typing then). */
    var beforeApplyForTests: (suspend (buffer: Long) -> Unit)? = null

    /** Tests: how many messages the host had begun when each preflight ran. */
    val preflightBeginsForTests = ArrayList<Int>()

    fun handles(name: String): Boolean = name in NAMES

    // Dispatch

    /** [cardId]: the card key the host made for this call (CodeEditorHost.beginCall); [toolUseId] the provider's. */
    suspend fun execute(name: String, argsJson: String, toolUseId: String, cardId: String): EditorHostToolResult {
        val host = host
        val session = host?.session
        if (host == null || session == null || !session.isOpen) return fail("unavailable", "The project isn't open. Ask the user to open it.")
        val args = runCatching { JSONObject(argsJson) }.getOrNull() ?: return fail("invalid_args", "The arguments aren't a JSON object.")
        val files = CodeFileTools(this, host, session)
        return when (name) {
            "file_read" -> files.read(args)
            "file_write" -> files.write(args, cardId)
            "file_edit" -> files.edit(args, cardId)
            "file_search" -> files.search(args)
            "file_delete" -> files.delete(args, toolUseId, cardId)
            else -> phase4(name, args, toolUseId, cardId)
        }
    }

    /**
     * Phase 4 Task 10's tools: every argument outside the tool's allowlist ([ALLOWED_ARGUMENTS]: a `force`, a token, a URL,
     * a card id) is refused before anything runs. The ones that change something only make a card the person taps.
     */
    private suspend fun phase4(name: String, args: JSONObject, toolUseId: String, cardId: String): EditorHostToolResult {
        val allowed = ALLOWED_ARGUMENTS[name] ?: return fail("invalid_args", "Code has no tool named $name.")
        args.keys().asSequence().sorted().firstOrNull { it !in allowed }?.let { return fail("invalid_args", "$name takes no $it.") }
        val host = host ?: return fail("unavailable", "The project isn't open. Ask the user to open it.")
        val git = CodeGitTools(host)
        val github = CodeGitHubTools(host)
        return when (name) {
            "git_status" -> git.status()
            "git_diff" -> git.diff(args)
            "git_commit" -> git.commitTool(args, cardId)
            "git_push" -> git.pushTool(args, cardId)
            "github_pr_create" -> github.pullRequestTool(args, cardId)
            "github_checks" -> github.checksTool(args, cardId)
            "build_machine_run" -> CodeRunTools(host).runTool(args, toolUseId, cardId)
            // Phase 5 Task 10: questions to a language server the person already started (read-only; nothing starts one).
            "lsp_diagnostics", "lsp_definition", "lsp_references" -> {
                val session = host.session ?: return fail("unavailable", "The project isn't open. Ask the user to open it.")
                val lsp = CodeLspTools(this, host, session)
                when (name) {
                    "lsp_diagnostics" -> lsp.diagnostics(args, cardId)
                    "lsp_definition" -> lsp.definition(args, cardId)
                    else -> lsp.references(args, cardId)
                }
            }
            else -> fail("invalid_args", "Code has no tool named $name.")
        }
    }

    // Paths

    /**
     * [path] relative to the project root ("" is the root itself): relative already, or absolute under the guest root.
     * Null when it is outside the project: `..` anywhere, another absolute path (any absolute path for a folder the
     * runtime can't see), or a NUL.
     */
    fun relative(path: String): String? {
        if ('\u0000' in path) return null
        var rest = path
        if (path.startsWith("/")) {
            val root = project.guestRoot?.trimEnd('/') ?: return null
            val normalized = GuestPaths.normalize(path)
            val parts = normalized.split('/').filter { it.isNotEmpty() && it != "." }
            if (".." in parts) return null
            val rootParts = root.split('/').filter { it.isNotEmpty() }
            if (parts.size < rootParts.size || parts.subList(0, rootParts.size) != rootParts) return null
            rest = parts.drop(rootParts.size).joinToString("/")
        }
        val parts = ArrayList<String>()
        for (part in rest.split('/')) {
            if (part.isEmpty() || part == ".") continue
            if (part == "..") return null
            parts += part
        }
        return parts.joinToString("/")
    }

    /**
     * The project's folder inside the runtime when the runtime can see it: a library project whose folder is in the
     * shared library the guest mounts (`filesDir/senko-global/shared/Code`). Null for a folder opened elsewhere (and for
     * a test store's library, which the guest can't see).
     */
    val shellRoot: String? = runtimeRoot(project)

    // The shell

    /**
     * `shell_execute` while the project is open: in the project root, classified first, asking when the classifier finds
     * a risk, then a rescan so tabs and the tree see what the command changed. A folder the runtime can't see gets no
     * scope (the preflight answers `shell_unavailable`; the file tools still work).
     */
    fun shellPolicy(): EditorShellPolicy {
        val scope = shellRoot?.let { ShellScope.CodeProject(it, CodeShellEnvironment.home(project.id)) }
        val tools = WeakReference(this)
        return EditorShellPolicy(
            scope = scope,
            preflight = { command, toolUseId ->
                // A null answer from the tools means "run"; only tools that are gone answer "unavailable".
                val live = tools.get()
                if (live == null) fail("unavailable", "The project isn't open.").text else live.preflight(command, toolUseId)
            },
            finished = { command, toolUseId, exitCode, output -> tools.get()?.commandFinished(command, toolUseId, exitCode, output) },
        )
    }

    /** Null: the command runs. Otherwise the tool's answer, and nothing runs. [toolUseId]: the provider's; the call gets its own card key here. */
    suspend fun preflight(command: String, toolUseId: String): String? {
        preflightBeginsForTests += host?.beginsForTests ?: -1
        // Every shell call the host sees gets its card key now, asking or not, so its row finds it by rank.
        val key = host?.beginCall(toolUseId, SHELL) ?: toolUseId
        // l10n-ok: model-only tool result.
        if (shellRoot == null) return "shell_unavailable: this folder is outside Senko's Linux runtime; copy it into Code to run commands. The file tools still work."
        val session = host?.session
        if (session == null || !session.isOpen) return fail("unavailable", "The project isn't open.").text
        return when (val action = CodeTrust.action(command, session)) {
            CodeTrust.ShellAction.Run -> null
            is CodeTrust.ShellAction.Ask -> {
                val allowed = ask(CodeApprovalRequest(toolUseId, CodeApprovalRequest.Kind.Shell(action.risks), command, cardId = key))
                // l10n-ok: model-only tool result.
                if (allowed) null else "authorization_denied: The user declined running this command (${CodeTrust.describe(action.risks)}). Don't try another way."
            }
        }
    }

    /**
     * After a command: the open files' folders and the tree's are read again; changed clean tabs reload. The command's
     * card keeps what ran (as the host ran it), its exit status, the last lines of its output and the whole output.
     */
    suspend fun commandFinished(command: String = "", toolUseId: String = "", exitCode: Int? = null, output: String = "") {
        val host = host
        if (host != null && toolUseId.isNotEmpty()) {
            val key = host.currentCall(toolUseId) ?: host.beginCall(toolUseId, SHELL)
            val plain = CodePlainOutput.plain(output)
            val transcriptId = UUID.randomUUID().toString()
            host.cards.saveTranscript(transcriptId, plain)
            val lines = plain.split("\n").dropLastWhile { it.isBlank() }
            val card = CodeCommandCard(command, CodeCommandCard.DEVICE_TARGET, exitCode, lines.takeLast(CodeCommandCard.TAIL_LINES), transcriptId)
            host.cards.update(key, host.chatSessionId) { it.copy(command = card) }
            host.endCall(toolUseId)
        }
        lastRescan = rescan()
        if (lastRescan.isNotEmpty()) host?.commandsChangedFiles()
    }

    /**
     * Asks the person ([broker]) and keeps the request and its answer on the call's card ([CodeApprovalRequest.cardId] is
     * the host's card key, so an answer binds to this call alone).
     */
    suspend fun ask(request: CodeApprovalRequest): Boolean {
        val key = request.cardId ?: request.toolUseId
        host?.cards?.update(key, host?.chatSessionId) { it.copy(approval = CodeApprovalCard(request, null)) }
        var allowed = false
        try {
            allowed = broker.request(request)
        } finally {
            // A Stop (cancelled) is a no too.
            host?.cards?.update(key, null) { it.copy(approval = it.approval?.copy(decision = allowed)) }
        }
        return allowed
    }

    /** Whether Senko's own changes may write [path]: a file of the project, relative already, not in `.git/`, not out through a link. */
    fun isWritable(path: String): Boolean {
        val host = host ?: return false
        val session = host.session ?: return false
        if (path.isEmpty() || relative(path) != path) return false
        val files = CodeFileTools(this, host, session)
        return !files.isGitInternal(path) && !files.leavesProject(path)
    }

    /** Accept of a waiting suggestion: its accepted card, or null (out of date: nothing written). */
    suspend fun applySuggestion(suggestion: CodePendingSuggestions.Pending): CodeDiffCard? {
        val host = host ?: return null
        val session = host.session ?: return null
        if (!session.isOpen) return null
        return CodeFileTools(this, host, session).apply(suggestion)
    }

    /** Saves a buffer Undo wrote (as Senko's own edits are), and lets the tab know. */
    suspend fun saveAfterUndo(buffer: Long, revision: Long) {
        val host = host ?: return
        val session = host.session ?: return
        runCatching { withContext(Dispatchers.IO) { session.save(buffer, force = false) } }
            .onSuccess { host.workspace?.engineSaved(buffer, it) }
            .onFailure { if (it is kotlinx.coroutines.CancellationException) throw it }
    }

    /** The workspace's rescan (tabs and tree follow), or the engine's alone with no workspace. */
    suspend fun rescan(): List<CodeChange> {
        val host = host ?: return emptyList()
        host.workspace?.let { return it.foregrounded() }
        val session = host.session ?: return emptyList()
        return withContext(Dispatchers.IO) { runCatching { session.rescan(listOf("")) }.getOrDefault(emptyList()) }
    }

    // Read tokens

    /** What a `revision` the model holds stands for: a file's path and a digest of the text Senko read (or wrote) there. */
    data class ReadRecord(val path: String, val digest: String)

    private val reads = LinkedHashMap<Long, ReadRecord>()

    /** A new token for [text] read at [path]. */
    fun token(path: String, text: String): Long {
        val token = nextToken.incrementAndGet()
        reads[token] = ReadRecord(path, digest(text))
        while (reads.size > MAX_READS) reads.remove(reads.keys.first())
        return token
    }

    /** Whether [token] is a read of [path] whose text is exactly [text] now. */
    fun isCurrent(token: Long, path: String, text: String): Boolean {
        val record = reads[token] ?: return false
        return record.path == path && record.digest == digest(text)
    }

    // Build machines

    /**
     * The build-machine card for [command] on [machine] (Phase 4 Task 10) under the call's card key [cardId], and the
     * tool's answer once the person tapped it (or the run ended first). The name is Phase 3's; by ruling (2026-11-29)
     * nothing is remembered for build machines: every call asks, whatever `trustedBuildMachines` holds (no longer read).
     * The run starts only from the card's own Run once (CodeActionCards.confirm).
     */
    suspend fun requestOncePerProject(machine: com.usesenko.app.code.run.BuildMachine, command: String, toolUseId: String, cardId: String): String {
        val host = host ?: return CodeActionCards.UNAVAILABLE
        return host.actionCards.propose(cardId, CodeRunTools.card(machine, command))
    }

    companion object {
        /**
         * [project]'s folder inside the runtime when the runtime can see it (see [shellRoot]); the one rule the Code shell
         * and the Run tab's runs on this device share.
         */
        fun runtimeRoot(project: CodeProject): String? {
            val guestRoot = project.guestRoot ?: return null
            if (!guestRoot.startsWith(CodeProject.GUEST_LIBRARY)) return null
            val name = guestRoot.removePrefix(CodeProject.GUEST_LIBRARY)
            val library = CodeStore.runtimeLibrary ?: return null
            val expected = runCatching { File(library, name).canonicalPath }.getOrNull()
            val actual = runCatching { project.hostRoot.canonicalPath }.getOrNull()
            return if (expected != null && expected == actual) guestRoot else null
        }

        /** The shell's tool name: its calls' card family. */
        const val SHELL = "shell_execute"

        /** The built-in tools Code takes over. */
        val REPLACED: Set<String> = setOf("file_read", "file_write", "file_edit")

        /** Reads kept per project; an older token is unknown, and an unknown token is stale. */
        const val MAX_READS = 256

        /**
         * The model's `revision`s: tokens that never repeat (one counter for the app's life, started from the clock, so a
         * reopened project never hands out an old number again). The engine's own revisions start again at 0 for every
         * opened buffer, so they can't tell an old read from a new one for a file no tab holds.
         */
        private val nextToken = AtomicLong(System.currentTimeMillis() * 1_000)

        fun digest(text: String): String =
            MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

        /** A model-facing failure: the code first, so the model can branch on it. English: only the model reads it. */
        // l10n-ok: model-only tool result.
        fun fail(code: String, message: String) = EditorHostToolResult("$code: $message", false)

        private fun param(type: String, description: String) = AgentToolParam(type, description)

        private fun tool(name: String, description: String, required: List<String>, fields: List<Pair<String, AgentToolParam>>): AgentToolDefinition {
            // l10n-ok: model-only tool text.
            val all = listOf("tool_title" to param("string", "A short summary, about 5–10 words, in the user's language for the live tool header.")) + fields
            return AgentToolDefinition(name, description, linkedMapOf(*all.toTypedArray()), listOf("tool_title") + required, all.map { it.first })
        }

        // l10n-ok: model-only tool text (the definitions below).
        private const val PATH = "Path relative to the project root, or absolute inside it."
        private const val LSP_LINE = "1-based line number, as file_read shows it."
        private const val LSP_COLUMN = "1-based column in UTF-16 units. Give this or symbol."
        private const val LSP_SYMBOL = "A name on that line; its first whole-word match is used. Give this or column."
        private const val REVISION = "The revision file_read reported. If the file changed since, nothing is written and the answer is stale_revision."

        /** `file_read`, `file_write` and `file_edit` in Code's shapes, then `file_search` and `file_delete`. */
        val DEFINITIONS: List<AgentToolDefinition> = listOf(
            tool("file_read", "Read a file of the project as the editor has it now, unsaved changes included. Text comes with line numbers in its window header, the file's revision and its kind (text, read-only or binary); binary data gets a short hex preview.", listOf("path"), listOf(
                "path" to param("string", PATH),
                "offset" to param("integer", "First line, starting at 1. Ignored for tail reads. Pass the header's next_offset back here to continue a truncated read."),
                "lines" to param("integer", "Maximum number of lines to read; omit to use the remaining file."),
                "direction" to param("string", "Read from the head (default) or tail of the file."),
                "max_length" to param("integer", "Character budget, default 15000. Use smaller line windows when a read is truncated."),
            )),
            tool("file_write", "Create a file of the project, or replace or append to one, as one change the user can undo. Missing folders are created. For content above about 8 KB, write a first chunk and append the rest.", listOf("path", "content"), listOf(
                "path" to param("string", PATH),
                "content" to param("string", "Text to write. Split large content into smaller append calls."),
                "append" to param("boolean", "Append instead of replacing; default false."),
                "create_dirs" to param("boolean", "Create missing parent folders; they are created in any case."),
                "revision" to param("integer", REVISION),
            )),
            tool("file_edit", "Replace old_string in a file of the project, as one change the user can undo. Read the file first and give a unique exact match, or set replace_all. An empty new_string deletes the matched text.", listOf("path", "old_string", "new_string"), listOf(
                "path" to param("string", PATH),
                "old_string" to param("string", "Existing text to match; include enough surrounding context to make it unique."),
                "new_string" to param("string", "Replacement text; use an empty string to delete the match."),
                "replace_all" to param("boolean", "Replace every match; default false."),
                "revision" to param("integer", REVISION),
            )),
            tool("file_search", "Search the project's files as saved on disk (unsaved editor changes aren't searched). Ignored files (.gitignore) are skipped. Answers path:line: text lines.", listOf("pattern"), listOf(
                "pattern" to param("string", "Text to find, or a regular expression with regex."),
                "regex" to param("boolean", "Treat pattern as a regular expression; default false."),
                "case_sensitive" to param("boolean", "Match case; default false."),
                "include" to param("string", "Only files matching these globs, comma-separated (for example *.kt,src/**)."),
                "exclude" to param("string", "Skip files matching these globs, comma-separated."),
                "max_results" to param("integer", "Most matches to return; default 200, at most 2000."),
            )),
            tool("file_delete", "Move a file or folder of the project to the project's trash. The user is always asked first.", listOf("path"), listOf(
                "path" to param("string", PATH),
            )),
            // Phase 4 Task 10: git, GitHub and build machines. The ones that change something only make a card the user
            // taps; they answer after the tap ({"status":"done"|"declined"|"failed"|"waiting",…}).
            tool("git_status", "The project's git status: branch, commit, upstream with ahead/behind, and the staged, unstaged and conflicted files.", emptyList(), emptyList()),
            tool("git_diff", "One file's git diff: its unstaged changes against the index, or with staged its staged changes against HEAD.", listOf("path"), listOf(
                "path" to param("string", PATH),
                "staged" to param("boolean", "The staged changes instead; default false."),
            )),
            tool("git_commit", "Propose a commit of what is staged (after staging paths, if given). The user sees the files, tree, parents, author and message on a card and commits or cancels; nothing is committed until they tap Commit.", listOf("message"), listOf(
                "message" to param("string", "The commit message (the user may edit it)."),
                "paths" to param("string", "Project paths to stage first, one per line (optional)."),
            )),
            tool("git_push", "Propose pushing a branch (default: the current one) to its remote at the address the app stores. The user sees the remote, branch and commit on a card, asks the remote what will be sent, and only then can tap Push. Never forced.", emptyList(), listOf(
                "branch" to param("string", "A local branch; default the checked-out one."),
            )),
            tool("github_pr_create", "Propose a GitHub pull request from the current branch, which must already be pushed. The user sees the repository, branches, title and body on a card and may edit them; nothing is created until they tap Open pull request.", listOf("title"), listOf(
                "title" to param("string", "The pull request's title."),
                "body" to param("string", "Its description; default empty."),
                "base" to param("string", "The branch to merge into; default the repository's default branch."),
            )),
            tool("github_checks", "The GitHub checks of a branch (default the current one): {state, checks, failed:[{name, summary}]}. Also shows a live checks card.", emptyList(), listOf(
                "ref" to param("string", "A branch name; default the checked-out one."),
            )),
            tool("build_machine_run", "Propose running a shell command on one of the user's build machines (the project is synced there first). The user sees the machine and the whole command and taps Run once or Don't run, every time. Answers with the exit code and the output's last lines.", listOf("command"), listOf(
                "command" to param("string", "The command, exactly as it should run on the machine."),
                "machine" to param("string", "The machine's name; needed when there is more than one."),
            )),
            // Phase 5 Task 10: questions to a language server the person already started (read-only; nothing starts one).
            tool("lsp_diagnostics", "The problems the project's running language server reports (errors, warnings, notes), for one file or the whole project, with 1-based lines and columns. After your own edit it waits up to 5 seconds for the server to report on it (settled). If no server is running it answers needsServer: only the user can start one.", emptyList(), listOf(
                "path" to param("string", "A file of the project; omit for every file the running servers report on."),
                "severity" to AgentToolParam("string", "The least severe to include: error, warning or info. Default: everything.", listOf("error", "warning", "info")),
            )),
            tool("lsp_definition", "Where the symbol at a place in a file is defined, from the project's running language server: locations with 1-based line and column and the line's text. A place outside the project gives only its file name. If no server is running it answers needsServer: only the user can start one.", listOf("path", "line"), listOf(
                "path" to param("string", PATH),
                "line" to param("integer", LSP_LINE),
                "column" to param("integer", LSP_COLUMN),
                "symbol" to param("string", LSP_SYMBOL),
            )),
            tool("lsp_references", "Every reference to the symbol at a place in a file, from the project's running language server: locations with 1-based line and column and the line's text (at most 200). If no server is running it answers needsServer: only the user can start one.", listOf("path", "line"), listOf(
                "path" to param("string", PATH),
                "line" to param("integer", LSP_LINE),
                "column" to param("integer", LSP_COLUMN),
                "symbol" to param("string", LSP_SYMBOL),
                "includeDeclaration" to param("boolean", "Include the declaration itself; default true."),
            )),
        )

        /** The arguments each Phase 4 tool takes: anything else (a `force`, a token, a URL) is refused before anything runs. */
        val ALLOWED_ARGUMENTS: Map<String, Set<String>> = mapOf(
            "git_status" to setOf("tool_title"),
            "git_diff" to setOf("tool_title", "path", "staged"),
            "git_commit" to setOf("tool_title", "message", "paths"),
            "git_push" to setOf("tool_title", "branch"),
            "github_pr_create" to setOf("tool_title", "title", "body", "base"),
            "github_checks" to setOf("tool_title", "ref"),
            "build_machine_run" to setOf("tool_title", "command", "machine"),
            "lsp_diagnostics" to setOf("tool_title", "path", "severity"),
            "lsp_definition" to setOf("tool_title", "path", "line", "column", "symbol"),
            "lsp_references" to setOf("tool_title", "path", "line", "column", "symbol", "includeDeclaration"),
        )

        /**
         * What a Code chat lists while its project isn't open: the tools that aren't built-ins (EditorDocumentCatalog
         * answers them with the shared "isn't open" text; the built-in file tools stay the chat's own).
         */
        val STUB_DEFINITIONS: List<AgentToolDefinition> = DEFINITIONS.filter { it.name !in REPLACED }

        private val NAMES = DEFINITIONS.map { it.name }.toSet()
    }
}
