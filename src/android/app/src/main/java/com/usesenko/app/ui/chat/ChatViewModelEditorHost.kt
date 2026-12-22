package com.usesenko.app.ui.chat

// Editor host: an open editor (Slides, Sheets, Docs, ...) attaches to a chat
// and adds its tools, a prompt section and a per-request context note.
// Without a host or document the chat behaves exactly as before.

import com.usesenko.app.agent.PromptTags
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.sandbox.ShellScopeRegistry
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.tools.FileEditTool
import com.usesenko.app.tools.FileReadTool
import com.usesenko.app.tools.FileWriteTool
import com.usesenko.app.tools.ReadImageTool
import com.usesenko.app.tools.ToolExecutionResult
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.EditorContextNote
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import com.usesenko.app.ui.editor.host.EDITOR_UNSEEN_NOTE
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.host.EditorToolCall
import java.lang.ref.WeakReference
import java.util.Collections
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.withContext

private const val EDITOR_TAG = "EditorHost"

/** What an editor tool call returns while the chat's document isn't open. */
internal const val EDITOR_STUB_TEXT = "The document isn't open. Ask the user to open it to make changes."

/** Every name [executeTool] handles itself. An editor tool with one of these names would never reach the host. */
internal val EDITOR_BUILT_IN_TOOL_NAMES: Set<String> = setOf(
    "shell_execute", FileReadTool.NAME, FileWriteTool.NAME, FileEditTool.NAME,
    "memory_write", "memory_get", "browser_use", ReadImageTool.NAME,
)

private val loggedCollisions: MutableSet<String> = Collections.synchronizedSet(HashSet())

/** The only built-in tools a host may take over ([ChatEditorHost.replacesBuiltInTools]). */
internal val REPLACEABLE_BUILT_IN_TOOL_NAMES: Set<String> = setOf(FileReadTool.NAME, FileWriteTool.NAME, FileEditTool.NAME)

private val loggedBadReplacements: MutableSet<String> = Collections.synchronizedSet(HashSet())

/** The chat's own file tools: a Code conversation with no host has none of them (reads included). */
internal val HOSTLESS_REFUSED_TOOLS: Set<String> = setOf(FileReadTool.NAME, FileWriteTool.NAME, FileEditTool.NAME)

// l10n-ok: model-only tool result.
internal const val NO_HOST_WRITE_TEXT = "unavailable: this conversation belongs to a Code project that isn't open, so it has no file tools. Ask the user to open the project in Code."

// l10n-ok: model-only tool result.
internal fun codeToolUnavailableText(name: String) =
    "unavailable: $name isn't available in a Code project's conversation. Use the project's file tools and its shell; tell the user what you need instead."

/**
 * What a refused tool answers in a chat taken for a Code conversation only because the chat store couldn't say which
 * kind it is (fail closed): it may be an ordinary chat, so nothing names Code.
 */
// l10n-ok: model-only tool result.
internal const val STORE_UNAVAILABLE_TEXT = "unavailable: the chat store couldn't be read, so this tool can't run right now. Try again in a moment; if it keeps failing, tell the user."

/** What `shell_execute` answers in a conversation that owns its shell (Code) while it has none. */
// l10n-ok: model-only tool result.
internal const val NO_SHELL_TEXT = "shell_unavailable: this conversation belongs to a Code project that isn't open, so it has no shell. Ask the user to open the project in Code, or use the file tools once it is open."

/** How an editor holds a chat (iOS twin: EditorAttachMode). */
enum class EditorAttachMode {
    /**
     * The chat lives inside the editor: it belongs to the editor's document and leaves the foreground service,
     * overlay and notifications to the editor. A detach stops its reply.
     */
    EMBEDDED,

    /**
     * The editor only lends its tools, prompt section and note to a normal chat (a chat-opened browser). The chat
     * keeps its own documentRef, tracking and notifications, and a detach leaves its reply going.
     */
    TOOLS_ONLY,
}

/** The attached editor, if it is still open. */
val ChatViewModel.editorHost: ChatEditorHost? get() = editorHostRef?.get()

/** How the current editor is attached; null when none is. */
val ChatViewModel.editorAttachMode: EditorAttachMode?
    get() = if (editorHost == null) null else lastEditorAttachMode ?: EditorAttachMode.EMBEDDED

/** True while an editor is attached [EditorAttachMode.EMBEDDED]: a tools-only attach stays a normal chat. */
val ChatViewModel.isEmbedded: Boolean get() = editorAttachMode == EditorAttachMode.EMBEDDED

/**
 * Hands this chat to an open editor: its tools, prompt section and note join every request from now on.
 * [EditorAttachMode.EMBEDDED] also makes the chat the document's; [EditorAttachMode.TOOLS_ONLY] leaves it a normal
 * chat (its documentRef untouched).
 */
fun ChatViewModel.attach(host: ChatEditorHost, mode: EditorAttachMode = EditorAttachMode.EMBEDDED) {
    // A Code conversation never takes a lent (tools-only) host: its tools, prompt section and page note are not the
    // project's. Refused here, whoever calls, by what is known without waiting (its stored kind or a project command).
    if (mode == EditorAttachMode.TOOLS_ONLY && isCodeConversationNow) {
        AppLogger.warning(EDITOR_TAG, "[EditorHost] attach refused: a tools-only host on a Code conversation")
        return
    }
    if (mode == EditorAttachMode.EMBEDDED) {
        documentRef?.let { loaded ->
            if (!loaded.sameDocument(host.documentRef)) {
                AppLogger.warning(EDITOR_TAG, "[EditorHost] attach: host document ${host.documentRef.kind}/${host.documentRef.id} differs from the chat's ${loaded.kind}/${loaded.id}")
            }
        }
    }
    lastEditorAttachMode = mode
    editorHostRef = WeakReference(host)
    if (mode == EditorAttachMode.EMBEDDED) documentRef = host.documentRef
    // A conversation that owns its shell is known as one from now on (host tools, the terminal's typed commands).
    if (conversationOwnsShell) markShellOwned()
    AppLogger.info(EDITOR_TAG, "[EditorHost] attach kind=${host.documentRef.kind} mode=$mode session=${sessionIdForLog()}")
}

/**
 * The editor is going away. Embedded: a running reply is stopped first, so it ends as a Stop, and
 * [ChatViewModel.documentRef] stays (the chat still belongs to it). Tools-only: the reply keeps going as a normal
 * chat turn; its editor tools get the stub from now on.
 * [dropHandOff] false (a trip to the background of an editor that stays open, Code) keeps a hand-off the compact
 * question holds: the main chat was told it is queued, and the question shows again when the editor attaches.
 */
fun ChatViewModel.detach(dropHandOff: Boolean = true) {
    val running = _isStreaming.value
    // The last attach's mode, read even if the weak host is already gone.
    val toolsOnly = lastEditorAttachMode == EditorAttachMode.TOOLS_ONLY
    AppLogger.info(EDITOR_TAG, "[EditorHost] detach toolsOnly=$toolsOnly running=$running session=${sessionIdForLog()}")
    // Run or not: the host lets go of what still waits for the person (an approval is a no).
    editorHost?.let { host -> runCatching { host.chatDetached() }.onFailure { AppLogger.error(EDITOR_TAG, "[EditorHost] chatDetached failed: ${it.javaClass.simpleName}") } }
    if (running && !toolsOnly) cancelStream()
    if (dropHandOff) dropHeldHandOff()
    if (toolsOnly) {
        // A reply already streaming may still call the host's tools: they stay offered for the live runs and answer as
        // closed, without giving the chat a document.
        val host = editorHost
        val runs = liveEditorRuns.orEmpty()
        if (host != null && runs.isNotEmpty()) {
            val detached = DetachedEditorTools(host.tools, EditorDocumentCatalog.stubTextForKind(host.documentRef.kind) ?: EDITOR_STUB_TEXT)
            runs.forEach { it.detachedTools = detached }
        }
    }
    editorHostRef = null
}

/** A task the main chat handed over and the compact question still holds goes: it was for the project, now closed. */
fun ChatViewModel.dropHeldHandOff() {
    if (pendingSendTurn?.handOff != true) return
    pendingSendTurn = null
    _showCompactBeforeSendPrompt.value = false
}

private fun ChatViewModel.sessionIdForLog(): String = runCatching { sessionId.take(8) }.getOrDefault("nil")

/**
 * The built-in names the attached host takes over: its [ChatEditorHost.replacesBuiltInTools], keeping only replaceable
 * names. A host naming any other built-in is a programming error, logged once and ignored.
 */
val ChatViewModel.replacedBuiltInToolNames: Set<String>
    get() {
        val asked = editorHost?.replacesBuiltInTools ?: return emptySet()
        if (asked.isEmpty()) return emptySet()
        for (name in asked - REPLACEABLE_BUILT_IN_TOOL_NAMES) {
            if (loggedBadReplacements.add(name)) {
                AppLogger.error(EDITOR_TAG, "[EditorHost] ignored replacesBuiltInTools '$name': only file_read, file_write and file_edit can be replaced")
            }
        }
        return asked intersect REPLACEABLE_BUILT_IN_TOOL_NAMES
    }

/** Whether a call to [name] goes to the attached host in place of the built-in tool. */
fun ChatViewModel.replacedBuiltIn(name: String): Boolean = name in replacedBuiltInToolNames

/**
 * Whether this conversation's shell belongs to its document (Code), by the document kind it is stored with, whether
 * or not the editor is attached now.
 */
val ChatViewModel.conversationOwnsShell: Boolean
    get() {
        val kind = documentRef?.kind ?: editorHost?.documentRef?.kind ?: return false
        return EditorDocumentCatalog.ownsShell(kind)
    }

/** A conversation that owns its shell (Code) as far as is known without waiting: its stored kind, or a project command. */
val ChatViewModel.isCodeConversationNow: Boolean
    get() = conversationOwnsShell || runCatching { activeSessionId }.getOrNull()?.let(ShellScopeRegistry::isOwned) == true

/**
 * Whether this chat's previews refuse page links into Senko (the preview's `linksGated`), answered without waiting and
 * failing closed: a Code conversation, and a stored chat whose kind isn't known yet (its row not read since launch, or
 * the read failed), are gated; a draft (no row; a Code draft carries its document) and a chat whose row was read with
 * another kind are not ([noteStoredKind]).
 */
val ChatViewModel.linksGated: Boolean
    get() {
        if (isCodeConversationNow) return true
        val session = runCatching { activeSessionId }.getOrNull()
        if (session.isNullOrEmpty() || com.usesenko.app.ui.navigation.isDraftSessionId(session)) return false
        return ExecutionCoordinator.knownOwnsShell(session) != false
    }

/** What the chat learned of its stored kind from its own row (read on load, or written on creation). */
internal fun ChatViewModel.noteStoredKind(sessionId: String) {
    if (conversationOwnsShell) ExecutionCoordinator.markOwned(sessionId) else ExecutionCoordinator.noteOrdinary(sessionId)
}

/** The same, asking the chat store when nothing is known yet; a store error counts as Code (fail closed). */
suspend fun ChatViewModel.isCodeConversation(): Boolean {
    if (isCodeConversationNow) return true
    val session = runCatching { activeSessionId }.getOrNull()?.takeIf { it.isNotEmpty() } ?: return false
    return ExecutionCoordinator.ownsShell(session)
}

/**
 * The only tools a Code conversation has, offered ([offering]) and run alike: the project's own tools (the attached
 * host's, or its kind's stubs while it isn't open, which answer that it isn't open), the built-in file tools the host
 * takes over, and the shell while the host has one. Everything else built in (`browser_use`, the memory tools,
 * `read_image`, and the chat's own file tools with no host) is never offered and answers `unavailable`: each would reach
 * what the Code shell's runtime walls off (other chats, memory, the person's web sessions, the device). iOS twin:
 * AIChatViewModel.codeConversationAllows.
 */
fun ChatViewModel.codeConversationAllows(name: String, offering: Boolean): Boolean {
    // A host lent tools-only (a chat-opened browser's Ask Senko) is never the project's: none of its tools, and nothing it
    // would take over, reach a Code conversation. The shell still answers by the conversation's own scope (none here).
    if (editorAttachMode == EditorAttachMode.TOOLS_ONLY) return name == "shell_execute" && !offering
    if (replacedBuiltIn(name)) return true
    if (name == "shell_execute") return if (offering) editorHost?.shellPolicy?.scope != null else true
    return name !in EDITOR_BUILT_IN_TOOL_NAMES && name in editorToolNames
}

/**
 * Where this conversation's commands run: the attached host's policy scope, the chat's own shell for an ordinary chat,
 * or null (no shell) for a conversation that owns its shell and has no host, or whose host has none.
 */
fun ChatViewModel.conversationShellScope(): ShellScope? {
    editorHost?.shellPolicy?.let { return it.scope }
    return if (conversationOwnsShell) null else ShellScope.Chat
}

/** Marks this chat's session as owning its shell (the coordinator then refuses it the chat's own, whoever asks). */
internal fun ChatViewModel.markShellOwned() {
    runCatching { activeSessionId }.getOrNull()?.takeIf { it.isNotEmpty() }?.let(ExecutionCoordinator::markOwned)
}

/**
 * The host's tools; else, for the rest of [run] when a tools-only host detached while it was live, that host's tools;
 * else the document kind's stubs. Only [run]'s own detached tools count, so a run still ending never lends them to the
 * next one (iOS reads the task-local EditorRun.current). Read on the agent loop's thread: [ChatEditorHost.tools] must be
 * immutable or thread-safe. Names taken by built-in tools are dropped, except the ones the host replaces.
 */
fun ChatViewModel.editorTools(): List<AgentToolDefinition> = editorTools(null)

/** [editorTools] in agent run [run]. */
internal fun ChatViewModel.editorTools(run: EditorRunState?): List<AgentToolDefinition> {
    val host = editorHost
    val detached = run?.detachedTools
    val ref = documentRef
    val tools = when {
        host != null -> host.tools
        detached != null -> detached.tools
        ref != null -> EditorDocumentCatalog.stubTools(ref.kind)
        else -> return emptyList()
    }
    val replaced = replacedBuiltInToolNames
    return tools.filter { tool ->
        if (tool.name !in EDITOR_BUILT_IN_TOOL_NAMES || tool.name in replaced) return@filter true
        if (loggedCollisions.add(tool.name)) {
            AppLogger.warning(EDITOR_TAG, "[EditorHost] dropped editor tool '${tool.name}': the name belongs to a built-in tool")
        }
        false
    }
}

val ChatViewModel.editorToolNames: Set<String> get() = editorToolNames(null)

/** The editor tool names offered in [run]. */
internal fun ChatViewModel.editorToolNames(run: EditorRunState?): Set<String> = editorTools(run).mapTo(HashSet()) { it.name }

/**
 * [base] with the editor tools offered in [run]: a built-in the host replaces takes the host's definition in its own
 * place (same name, once), the others are appended. Unchanged when there are none.
 */
internal fun ChatViewModel.withEditorTools(base: List<AgentToolDefinition>, run: EditorRunState? = null): List<AgentToolDefinition> {
    val merged = withEditorToolsMerged(base, run)
    // A Code conversation is offered only what it may run (codeConversationAllows).
    return if (isCodeConversationNow) merged.filter { codeConversationAllows(it.name, offering = true) } else merged
}

private fun ChatViewModel.withEditorToolsMerged(base: List<AgentToolDefinition>, run: EditorRunState?): List<AgentToolDefinition> {
    val extra = editorTools(run)
    if (extra.isEmpty()) return base
    val replaced = replacedBuiltInToolNames
    if (replaced.isEmpty()) return base + extra
    val own = extra.filter { it.name in replaced }.associateBy { it.name }
    return base.map { own[it.name] ?: it } + extra.filter { it.name !in replaced || base.none { b -> b.name == it.name } }
}

/** The host's prompt section, or the "isn't open" line for a document chat without its editor. */
fun ChatViewModel.editorPromptFragment(): String? {
    editorHost?.let { return it.promptSection.ifEmpty { null } }
    val ref = documentRef ?: return null
    return "This chat belongs to the ${ref.kind} \"${ref.name}\", which isn't open right now. You can't change it until the user opens it."
}

/**
 * What a request sends: the effective history with the editor's note on the
 * latest user turn. Built per request and never stored. The note is awaited
 * first, so the history is read after that suspension.
 */
suspend fun ChatViewModel.requestHistory(): List<LLMMessage> {
    val host = editorHost ?: return effectiveAgentHistory()
    val note = withContext(Dispatchers.Main.immediate) { host.contextNote() }
    return EditorContextNote.apply(note, effectiveAgentHistory())
}

/**
 * One agent run's editor state, owned by that [runAgentLoop] call and carried
 * in its coroutine context, so overlapping runs (a Stop does not wait for the
 * old run's finally) never end each other's message.
 */
internal class EditorRunState : AbstractCoroutineContextElement(Key) {
    companion object Key : CoroutineContext.Key<EditorRunState>

    /** The host `beginMessage()` was called on in this run, held strongly so a detach mid-run still gets its end. */
    @Volatile var messageHost: ChatEditorHost? = null

    /** Set when this run stopped at MAX_AGENT_TURNS. */
    @Volatile var hitTurnLimit = false

    /**
     * A tools-only host detached while this run was live: its tools stay offered for the rest of the run, and a call
     * answers the kind's closed text (the browser's `refusals.closed`) instead of "Unknown tool". Goes with the run, so
     * the next run has none of them.
     */
    @Volatile var detachedTools: DetachedEditorTools? = null
}

/** What a tools-only detach leaves the runs that were live: the host's tool definitions and its kind's closed answer (iOS twin: DetachedEditorTools). */
internal class DetachedEditorTools(val tools: List<AgentToolDefinition>, val stubText: String)

private val editorRunsLock = Any()

/** [run] is live until [endEditorRun]: a tools-only detach meanwhile leaves it the host's tools. */
internal fun ChatViewModel.beginEditorRun(run: EditorRunState) {
    synchronized(editorRunsLock) { liveEditorRuns = liveEditorRuns.orEmpty() + run }
}

/** [run] ended: the tools a detach left it go with it. */
internal fun ChatViewModel.endEditorRun(run: EditorRunState) {
    synchronized(editorRunsLock) { liveEditorRuns = liveEditorRuns.orEmpty().filter { it !== run } }
}

/**
 * Runs an editor tool call on the host (opening the run's message on it first); a tool a tools-only host left this run
 * answers its kind's closed text; else the stub: the kind's registered stub text, or the generic "isn't open". [toolId]
 * is the call's id, in the host's coroutine context as [EditorToolCall].
 */
internal suspend fun ChatViewModel.runEditorTool(name: String, argsJson: String, toolId: String? = null): ToolExecutionResult {
    val run = currentCoroutineContext()[EditorRunState]
    val host = editorHost
    if (host == null) {
        val detached = run?.detachedTools
        if (detached != null && detached.tools.any { it.name == name }) return ToolExecutionResult(detached.stubText, false)
        return ToolExecutionResult(EditorDocumentCatalog.stubText(name) ?: EDITOR_STUB_TEXT, false)
    }
    openEditorMessage(host)
    val call = toolId?.let(::EditorToolCall)
    return withContext(Dispatchers.Main.immediate + (call ?: kotlin.coroutines.EmptyCoroutineContext)) { host.handle(name, argsJson) }
        .toToolExecutionResult(seesPictures = currentModelHasNativeVision)
}

/** Opens the current run's message on [host] (its `beginMessage`), once per run. */
internal suspend fun ChatViewModel.openEditorMessage(host: ChatEditorHost) {
    val run = currentCoroutineContext()[EditorRunState]
    if (run == null) {
        AppLogger.warning(EDITOR_TAG, "[EditorHost] tool call outside an agent run; beginMessage skipped")
    } else if (run.messageHost == null) {
        run.messageHost = host
        withContext(Dispatchers.Main.immediate) { host.beginMessage() }
    }
}

// What an editor returns is not an app note, the same as file_read output.
internal fun EditorHostToolResult.toToolExecutionResult(seesPictures: Boolean): ToolExecutionResult {
    val output = PromptTags.neutralizeReminders(text)
    if (imagePng != null && !seesPictures) return ToolExecutionResult(output = output + "\n" + EDITOR_UNSEEN_NOTE, success = success)
    return ToolExecutionResult(
        output = output,
        success = success,
        imageData = imagePng,
        imageMimeType = if (imagePng != null) imageMime else null,
    )
}

/** Run epilogue: ends [run]'s message on the host it was begun on, if any. Runs at most once per begin. */
internal suspend fun ChatViewModel.finishEditorMessage(run: EditorRunState, outcome: EditorMessageOutcome) {
    val host = run.messageHost ?: return
    run.messageHost = null
    AppLogger.info(EDITOR_TAG, "[EditorHost] endMessage outcome=$outcome session=${sessionIdForLog()}")
    // Runs even when the run's coroutine is cancelled (a Stop or a detach).
    runCatching { withContext(NonCancellable + Dispatchers.Main.immediate) { host.endMessage(outcome) } }
        .onFailure { AppLogger.error(EDITOR_TAG, "[EditorHost] endMessage failed: ${it.message}") }
}

/**
 * How an agent run ended, for the host. [thrown] is what the run threw, if
 * anything; [cancelled] is a Stop that returned without throwing.
 */
internal fun editorRunOutcome(
    thrown: Throwable?,
    cancelled: Boolean,
    hitTurnLimit: Boolean,
    inlineError: Boolean,
): EditorMessageOutcome = when {
    thrown is CancellationException || cancelled -> EditorMessageOutcome.STOPPED
    thrown != null -> EditorMessageOutcome.FAILED
    hitTurnLimit -> EditorMessageOutcome.LIMIT
    inlineError -> EditorMessageOutcome.FAILED
    else -> EditorMessageOutcome.COMPLETED
}

/** True while the run is embedded in an editor: no service, overlay, keep-awake or completion notice. */
internal val ChatViewModel.trackingSuppressed: Boolean get() = isEmbedded || runTrackingSkipped

/**
 * Marks this chat's run active in [SessionActivityTracker], unless an editor
 * is attached: the user is watching the editor, so no foreground service,
 * overlay, keep-awake or reply notification. The choice is remembered for the
 * run, so a detach mid-run does not make it appear in the tracker half-way.
 */
internal fun ChatViewModel.markRunActive(onStop: (() -> Unit)? = null) {
    runTrackingSkipped = isEmbedded
    if (runTrackingSkipped) return
    SessionActivityTracker.setActive(activeSessionId, onStop)
}

/** Ends what [markRunActive] began; a no-op for a run that began embedded (its flag lasts until the next run starts). [also] is a draft id to clear too. */
internal fun ChatViewModel.markRunInactive(also: String? = null) {
    // The Home tabs this run held go back now, not after their grace (C2), embedded or not.
    releaseBorrowedTabs()
    // The flag stays until the next run begins, so the Stop and the run's own epilogue both stay silent.
    if (runTrackingSkipped) return
    SessionActivityTracker.setInactive(activeSessionId)
    also?.let(SessionActivityTracker::setInactive)
}
