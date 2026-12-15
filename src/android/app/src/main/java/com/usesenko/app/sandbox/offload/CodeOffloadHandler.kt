package com.usesenko.app.sandbox.offload

import android.content.Context
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.senko.CodeEditorDocuments
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.code.senko.CodeProject
import com.usesenko.app.office.core.DocsJson
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.QueuedPrompt
import com.usesenko.app.ui.chat.blocks.code.CodeProjectCard
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.restoreTurnComposer
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.chat.turnComposer
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.wait.ComposerState
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject

/**
 * `senko-code`: the main chat's way to Senko Code. It lists the projects, opens one on the Senko tab, and hands a task to
 * Senko inside the project's own conversation (the project's chat-list row), where the person reviews each change. It
 * gives the main chat nothing of the project but its name, path and the card: it never runs anything in the project,
 * passes no environment, files or attachments, and the task meets Code's classifier, approvals and diff cards like any
 * message typed there; nothing is approved ahead on the strength of the hand-off. A Code conversation's own shell never
 * reaches it (the dispatch's empty CodeShellHostTools allowlist). Registered only while [CodeFeature] is on
 * ([register]). Runs on the offload worker thread; the app's parts run on the main thread. iOS twin:
 * Code/Senko/MainChat/CodeOffloadBridge.swift.
 */
class CodeOffloadHandler(
    private val context: Context,
    /** Null: the app's ([Environment.live], made on first use). */
    environmentOverride: Environment? = null,
    /** Where a call comes from; tests inject it. */
    private val origin: (NativeOffloadRequest) -> OffloadSession.Origin = { OffloadSession.originOf(it, context.filesDir) },
) : NativeOffloadHandler {
    private val environment: Environment by lazy { environmentOverride ?: Environment.live(context) }

    /** Where projects come from and how one is shown; tests swap it. */
    class Environment(
        val recents: suspend () -> List<CodeRecent>,
        val store: CodeStore,
        /** Whether the calling project has a chat (its chat-list row). */
        val hasChat: suspend (DocumentRef) -> Boolean,
        /** Main thread: Senko is in front. */
        val isForeground: () -> Boolean,
        /** Main thread: shows the project on Senko (the chat-list row's launch). */
        val launch: (CodeProjectId) -> Unit,
        /** How long `ask` waits for the project's chat to attach. */
        val attachTimeoutMs: Long = 20_000,
        /** How long `open` and `ask` wait for the person's answer to the permission question. */
        val permissionTimeoutMs: Long = OffloadPermissionManager.PROMPT_TIMEOUT_MS,
    ) {
        companion object {
            fun live(context: Context): Environment {
                val app = context.applicationContext
                return Environment(
                    recents = { CodeCoordinator.shared(app).recents() },
                    store = CodeStore.application(app),
                    hasChat = { ref -> (app as? SenkoApp)?.chatRepositoryOrNull?.newestSessionForDocument(ref.kind, ref.id) != null },
                    isForeground = { ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) },
                    launch = { id -> app.startActivity(CodeEditorDocuments.intent(app, id)) },
                )
            }
        }
    }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = request.argv.drop(1)
        val call = when (val parsed = Arguments.parse(args)) {
            Arguments.Help -> return NativeOffloadResult(0, HELP + "\n")
            is Arguments.Invalid -> return failure(parsed.action, "invalid_args", parsed.message)
            is Arguments.Call -> parsed
        }
        // Only the runtime's owner says which chat this is; an unknown caller asks every time, in a bucket of its own.
        val from = origin(request)
        val session = (from as? OffloadSession.Origin.Shell)?.sessionId
        val grants = session ?: "$UNKNOWN_GRANTS${UUID.randomUUID()}"
        return try {
            try {
                runBlocking { execute(call, grants) }
            } finally {
                if (from == OffloadSession.Origin.Unknown) OffloadPermissionManager.clearSessionGrants(grants)
            }
        } catch (_: InterruptedException) {
            // The chat stopped the command.
            Thread.currentThread().interrupt()
            NativeOffloadResult(130, "")
        }
    }

    private suspend fun execute(call: Arguments.Call, grants: String): NativeOffloadResult {
        val env = environment
        val recents = try { env.recents() } catch (e: Exception) {
            if (e is InterruptedException) throw e
            return failure(call.action, "internal_error", "Code's projects couldn't be read.")
        }
        if (call.action == "list") {
            val projects = JSONArray()
            for (recent in recents) {
                projects.put(JSONObject().put("name", recent.title).put("path", guestPath(recent) ?: OUTSIDE_PATH)
                    .put("lastOpened", Instant.ofEpochMilli(recent.lastOpened).toString())
                    .put("hasChat", runCatching { env.hasChat(documentRef(recent)) }.getOrDefault(false)))
            }
            return success(call.action, JSONObject().put("projects", projects))
        }
        val project = call.project ?: return failure(call.action, "invalid_args", HELP)
        val recent = find(project, recents) ?: run {
            val names = recents.joinToString(", ") { it.title }.ifEmpty { "none" }
            return failure(call.action, "not_found", "No Code project is named \"$project\". Projects: $names.")
        }

        // A checked write: Ask Once, as the other project tools.
        when (OffloadPermissionManager.ask(PERMISSION, TOOL, grants, env.permissionTimeoutMs)) {
            true -> Unit
            false -> return failure(call.action, "authorization_denied",
                "Agent is not allowed to use Code. Open Settings → Permissions to change. Nothing was opened or sent.", exit = 4)
            null -> return failure(call.action, "authorization_denied",
                "Code permission request timed out; nothing was opened or sent.", exit = 4)
        }
        if (!onMain { env.isForeground() }) {
            return failure(call.action, "busy", "Bring Senko to the foreground before opening a Code project. Nothing was sent.")
        }
        val ref = documentRef(recent)
        val opened = onMain { env.isForeground() && CodeEditorDocuments.open(ref, env.store, env.launch) }
        if (!opened) {
            return failure(call.action, "unavailable", "Senko couldn't open that project in Code (it may no longer be there). Nothing was sent.")
        }
        val task = call.task ?: return success(call.action, card(recent, null, "opened"))

        // The project opens first, so the task is sent with its host attached (Code's tools, shell and approvals).
        val vm = awaitChat(recent.id, env.attachTimeoutMs)
            ?: return failure(call.action, "unavailable",
                "Code opened the project, but its chat wasn't ready in time, so the task wasn't sent. Try ask again.")
        if (!onMain { env.isForeground() }) {
            return failure(call.action, "busy", "Senko is no longer in the foreground, so the task wasn't sent. The project is open in Code.")
        }
        val handOff = onMain {
            // The host may have let go since (the project closed): nothing goes without Code's host.
            val host = CodeEditorHost.live(recent.id)
            if (host == null || vm.editorHost !== host) null else vm.handOffFromMainChat(HAND_OFF_PREFIX + task)
        } ?: return failure(call.action, "unavailable", "The project closed before the task could be sent, so the task wasn't sent. Try ask again.")
        return when (handOff) {
            CodeHandOff.Sent -> success(call.action, card(recent, task, "sent"))
            CodeHandOff.Queued -> success(call.action, card(recent, task, "queued"))
            is CodeHandOff.Refused -> failure(call.action, "busy", handOff.why)
        }
    }

    /** The project's chat once its host has attached it (the workspace's load), or null after [timeoutMs]. */
    private fun awaitChat(id: CodeProjectId, timeoutMs: Long): ChatViewModel? {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (true) {
            val vm = onMain {
                val host = CodeEditorHost.live(id)
                host?.chat?.vm?.value?.takeIf { it.editorHost === host }
            }
            if (vm != null) return vm
            if (System.currentTimeMillis() >= deadline) return null
            Thread.sleep(ATTACH_POLL_MS)
        }
    }

    private fun card(recent: CodeRecent, task: String?, status: String): JSONObject = JSONObject()
        .put("id", recent.id.raw).put("name", recent.title).put("status", status).apply { if (task != null) put("task", task) }
        .put("card", CodeProjectCard.fence(recent.id.raw, recent.title, task))

    private fun success(action: String, data: JSONObject) =
        NativeOffloadResult(0, DocsJson.write(JSONObject().put("ok", true).put("tool", TOOL).put("action", action).put("data", data)) + "\n")

    private fun failure(action: String, code: String, message: String, exit: Int = 1) =
        NativeOffloadResult(exit, DocsJson.write(JSONObject().put("ok", false).put("tool", TOOL).put("action", action)
            .put("error", JSONObject().put("code", code).put("message", message))) + "\n")

    private fun <T> onMain(block: () -> T): T = runBlocking(Dispatchers.Main) { block() }

    /** `senko-code`'s arguments: help, a refusal, or one call. Pure (unit tests). */
    sealed interface Arguments {
        data object Help : Arguments
        data class Invalid(val action: String, val message: String) : Arguments
        data class Call(val action: String, val project: String? = null, val task: String? = null) : Arguments

        companion object {
            /**
             * [args] without argv[0]. `--help` anywhere is help, except as `--task`'s value: a task can be any text,
             * `--help` and other dashes included. Only `--task` is a flag, only on `ask`, once, with a value.
             */
            fun parse(args: List<String>): Arguments {
                if (args.isEmpty() || args.first() == "help") return Help
                var i = 0
                while (i < args.size) {
                    if (args[i] == "--task") { i += 2; continue }
                    if (args[i] == "--help") return Help
                    i++
                }
                val action = args.first()
                val positional = ArrayList<String>()
                var task: String? = null
                var flags = 0
                i = 1
                while (i < args.size) {
                    val arg = args[i]
                    if (arg.startsWith("--") && arg.length > 2) {
                        if (arg != "--task" || i + 1 >= args.size) return Invalid(action, HELP)
                        flags++
                        task = args[i + 1]
                        i += 2
                    } else {
                        positional += arg
                        i++
                    }
                }
                return when (action) {
                    "list" -> if (positional.isEmpty() && flags == 0) Call("list") else Invalid(action, HELP)
                    "open" -> if (positional.size == 1 && flags == 0) Call("open", positional[0]) else Invalid(action, HELP)
                    "ask" -> when {
                        positional.size != 1 || flags > 1 -> Invalid(action, HELP)
                        task == null || task.isBlank() -> Invalid(action, "ask needs --task <text>.\n$HELP")
                        task.codePointCount(0, task.length) > MAX_TASK_CHARACTERS ->
                            Invalid(action, "The task is over $MAX_TASK_CHARACTERS characters. Shorten it; nothing was sent.")
                        else -> Call("ask", positional[0], task)
                    }
                    else -> Invalid(action, HELP)
                }
            }
        }
    }

    companion object {
        const val TOOL = "senko-code"
        /** The permission row's tool name (OffloadPermissionManager.toolRegistryFor). */
        const val PERMISSION = "code"
        /** The longest task `ask` takes, in characters. */
        const val MAX_TASK_CHARACTERS = 8_000
        /** What the project's chat stores before the task, so the person (and Senko) can see where it came from. */
        const val HAND_OFF_PREFIX = "From the main chat: " // l10n-ok: stored as the message's text, read by the model.
        /** A folder opened from elsewhere: the runtime can't see it. */
        const val OUTSIDE_PATH = "(outside Senko's shared folders; open it in Code)" // l10n-ok: model-only.
        private const val UNKNOWN_GRANTS = "senko-code-unknown-"
        private const val ATTACH_POLL_MS = 100L

        // l10n-ok: model-only help (iOS CodeAgentTool.help, word for word).
        const val HELP = """senko-code — Senko Code projects in /var/senko/shared/Code
  list
  open <project>
  ask <project> --task <text>
A project is a name from list. ask opens the project in Senko Code and gives the task
to Senko there, in that project's own conversation, where the user reviews the changes.
Don't edit project files from this chat. Requires the Code permission. Paste the returned card."""

        /** Registers the tool while [code] is on; with it off nothing is registered (ApplicationStartup). */
        fun register(code: Boolean, context: Context, register: (String, NativeOffloadHandler) -> Unit) {
            if (code) register(TOOL, CodeOffloadHandler(context))
        }

        fun documentRef(recent: CodeRecent): DocumentRef = DocumentRef(CodeEditorHost.KIND, recent.id.raw, recent.title)

        fun guestPath(recent: CodeRecent): String? = when (val location = recent.location) {
            is CodeProjectLocation.Library -> CodeProject.GUEST_LIBRARY + location.name
            is CodeProjectLocation.Folder -> null
        }

        /** A name from `list` (the newest of several with that name), else the one name that matches ignoring case. */
        fun find(name: String, recents: List<CodeRecent>): CodeRecent? {
            recents.filter { it.title == name }.maxByOrNull { it.lastOpened }?.let { return it }
            val loose = recents.filter { it.title.equals(name, ignoreCase = true) }
            return loose.singleOrNull()
        }
    }
}

/** How the project's chat took a hand-off. */
sealed interface CodeHandOff {
    data object Sent : CodeHandOff
    /** Behind the running turn, or held by the chat (a compaction question) until it goes. */
    data object Queued : CodeHandOff
    data class Refused(val why: String) : CodeHandOff
}

/**
 * The main chat's task as a user message in this (a Code project's) chat, by the ordinary send path: sent now, or queued
 * behind the running turn as a prompt typed while it runs. The person's own draft, attachments, pasted texts and card
 * notes in this chat stay theirs and nothing else rides along. Nothing is logged of the text. Main thread.
 */
internal fun ChatViewModel.handOffFromMainChat(text: String): CodeHandOff {
    if (_isStreaming.value) {
        val id = "queued_${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(8)}"
        _promptQueue.update { it + QueuedPrompt(id, text, emptyList()) }
        _messages.update { it + ChatMessage(id = "queued_msg_$id", role = "user", content = text, isQueued = true, queuedPromptId = id) }
        return CodeHandOff.Queued
    }
    // l10n-ok: model-only.
    if (_editingMessageId.value != null) return CodeHandOff.Refused("The person is editing a message in that project's chat. Nothing was sent; try again later.")
    // l10n-ok: model-only.
    if (_showCompactBeforeSendPrompt.value || _isCompacting.value) return CodeHandOff.Refused("That project's chat is waiting on the person (its history is being compacted). Nothing was sent; try again later.")
    val saved = turnComposer()
    val note = pendingTurnSourceNote
    val parkedBefore = pendingSendTurn
    restoreTurnComposer(ComposerState(draft = text, attachments = emptyList(), cardNotes = emptyList(), editingId = null, pastedTexts = emptyList()))
    pendingTurnSourceNote = null
    try {
        sendMessage(text, skipContextCheck = false)
        // Held by the compact question: the parked turn is the main chat's (Cancel drops it, the composer stays).
        pendingSendTurn?.takeIf { it !== parkedBefore }?.handOff = true
    } finally {
        restoreTurnComposer(saved)
        pendingTurnSourceNote = note
    }
    return when {
        _isStreaming.value -> CodeHandOff.Sent
        sendParkedForContext -> CodeHandOff.Queued
        // l10n-ok: model-only.
        else -> CodeHandOff.Refused("That project's chat can't take a message right now. Nothing was sent; try again later.")
    }
}
