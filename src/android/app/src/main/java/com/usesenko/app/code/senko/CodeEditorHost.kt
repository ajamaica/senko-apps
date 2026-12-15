package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.git.CodeChecksModel
import com.usesenko.app.code.git.CodeGitHub
import com.usesenko.app.code.git.GitHubCheckRun
import com.usesenko.app.code.git.GitHubClient
import com.usesenko.app.code.git.GitHubNames
import com.usesenko.app.code.senko.cards.CodeCardActions
import com.usesenko.app.code.senko.cards.CodeActionCardActions
import com.usesenko.app.code.senko.cards.CodeChecksCard
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.editor.panel.EditorChatSend
import kotlinx.coroutines.withContext
import com.usesenko.app.code.senko.cards.CodeCardFixtures
import com.usesenko.app.code.senko.cards.CodeCardRecord
import com.usesenko.app.code.senko.cards.CodeCardRow
import com.usesenko.app.code.senko.cards.CodeCardStore
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.ui.show
import com.usesenko.app.code.ui.showCode
import com.usesenko.app.ui.editor.host.EditorToolCards
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.resumeQueueIfIdle
import com.usesenko.app.ui.navigation.isDraftSessionId
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.host.EditorShellPolicy
import com.usesenko.app.ui.editor.host.EditorToolCall
import java.util.UUID
import kotlin.coroutines.coroutineContext
import com.usesenko.app.ui.editor.panel.EditorChatSession
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelState
import java.lang.ref.WeakReference

/** Where a Code project's chat comes from, and the panel's context line in the person's language. */
interface CodeSenkoChats {
    /** "<file name> · line <n>". */
    fun contextLine(file: String, line: Int): String

    /** The project's one chat ViewModel for [session] (shared with the chat screen), or null when there is no chat store (safe mode). */
    suspend fun load(session: EditorChatSession): ChatViewModel?

    /** [id] in the person's language; null: the host's English (tests). */
    fun string(@StringRes id: Int): String? = null

    /** The project's chat session now (its newest for [ref]), for dropping a deleted chat's cards; null when unknown. */
    suspend fun newestSessionId(ref: DocumentRef): String? = null
}

/**
 * A Code project on the shared editor chat: one per open project, made and kept by its workspace
 * ([CodeWorkspaceModel.senko]) for as long as the workspace is open, so Senko keeps working while the person is on Code,
 * Files, Git or Run. The chat holds it weakly. Its chat is the project's one chat (DocumentRef kind "code"), shared with
 * the chat screen through ChatViewModelStore. [documentRef], [tools] and [promptSection] are built once, here, and never
 * change (the agent loop reads them off the main thread); everything else runs on the main thread. iOS twin:
 * Code/Senko/CodeEditorHost.swift.
 */
@MainThread
class CodeEditorHost(
    val project: CodeProject,
    workspace: CodeWorkspaceModel?,
    /** Null: the chat never opens (tests that look at the host alone). */
    private val chats: CodeSenkoChats?,
    /** The project's engine session (the workspace's); null: the tools answer that the project isn't open. */
    val session: CodeSession? = workspace?.session,
    /** The approval timeout's clock (tests pass one they release by hand). */
    clock: CodeApprovalClock = CodeApprovalClock.SYSTEM,
    /** Where build-machine grants are kept; null: none are (tests that don't need it). */
    settings: CodeProjectSettingsStore? = null,
    /** The project's app-data folder, where `cards.json` lives; null keeps the cards in memory only. */
    cardsFolder: File? = null,
) : ChatEditorHost, EditorToolCards {
    private val workspaceRef = WeakReference(workspace)
    val workspace: CodeWorkspaceModel? get() = workspaceRef.get()

    val state = EditorPanelState()

    /** The project's chat. The workspace opens it as it loads and closes it as it closes. */
    val chat = EditorChatSession(project.documentRef, this, keepsChatOnBackground = true)

    /** What the chip points at, while [state]'s chip still shows its label. */
    var chip: CodeContextChip? = null
        private set

    /** The file and line [state]'s context line shows (null: the project's name). */
    private var shownPlace: Pair<String, Int>? = null
    private var unbindBackground: (() -> Unit)? = null
    private var closed = false

    /** The cards of Senko's work and the suggestions waiting (`cards.json` in the project's app data, read by [attach]). */
    val cards = CodeCardStore(cardsFolder, loadNow = false)

    /** Senko's edits of files the person is typing in (on the session's clock). */
    val pending = CodePendingSuggestions(this, session?.timeSource ?: kotlin.time.TimeSource.Monotonic)

    /** The diff cards the current message landed, in order: what the panel's one Undo takes back. */
    var messageCards: List<String> = emptyList()
        private set
    /** A command of the current message changed files (the Updated row says those stay). */
    private var commandsChanged = false
    /** The workspace closed: no card is drawn from here any more (the project's rows are today's pills). */
    var isClosed by mutableStateOf(false)
        private set
    /** The panel's Undo being worked out after a message (tests wait for it). */
    var messageUndoCheck: Job? = null
        private set
    /** Tests: how many Undos used the engine's own undo. */
    var engineUndosForTests = 0

    /** Where the host's own work runs (the message Undo, the prune): the main thread. */
    private val scope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate) }

    init {
        state.onRemoveChip = { setChip(null) }
        state.onUndo = { scope.launch { undoMessage() } }

        refreshContextLine()
        live.entries.removeAll { it.value.get() == null }
        live[project.id] = WeakReference(this)
    }

    // ChatEditorHost

    override val documentRef: DocumentRef = project.documentRef
    /** The project's tools, its shell policy and its approvals. */
    val agentTools = CodeAgentTools(this, clock, settings)

    /** The cards only the person's tap acts on (commit, push, pull request, build-machine run). */
    val actionCards = CodeActionCards(this, clock)

    /** Tests: the settings the git cards read instead of the app's. */
    var settingsForTests: CodeProjectSettingsStore? = null

    /**
     * The project's settings, from the same file the Git and Run tabs read (`<appData>/<id>/senko.json`): the remotes and
     * commit author the git cards use. Without a cards folder (tests), the tools' store.
     */
    val projectSettings: CodeProjectSettingsStore
        get() = settingsForTests ?: cards.folder?.parentFile?.let { CodeProjectSettingsStore(it) } ?: agentTools.settings
            ?: CodeProjectSettingsStore(java.io.File(System.getProperty("java.io.tmpdir") ?: "/", "code-settings-none"))

    /** `file_read`, `file_write` and `file_edit` in Code's shapes (they replace the chat's own), `file_search` and `file_delete`. */
    override val tools: List<AgentToolDefinition> = CodeAgentTools.DEFINITIONS
    override val replacesBuiltInTools: Set<String> = CodeAgentTools.REPLACED
    /** Fixed for the host's life (read off the main thread); its steps run on the main thread. */
    override val shellPolicy: EditorShellPolicy = agentTools.shellPolicy()
    override val promptSection: String = CodePrompt.section(project, shellAvailable = agentTools.shellRoot != null)

    /** Tests: how many messages began, and how each ended. */
    var beginsForTests = 0
        private set
    val outcomesForTests = ArrayList<EditorMessageOutcome>()

    override suspend fun contextNote(): String {
        // The chip line only while the panel still shows that chip (it stays as it was sent while a message runs).
        val shown = chip?.takeIf { state.chip.value?.label == it.label }
        val note = CodeContext.note(project, workspace, shown, pending = pending.all.size)
        // l10n-ok: model-only text. What the person did with Senko's cards after its last run ended.
        val later = actionCards.noteLines
        return if (later.isEmpty()) note else note + "\nSince your last message:\n" + later.joinToString("\n") { "- $it" }
    }

    override suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult {
        // l10n-ok: model-only tool result.
        if (!agentTools.handles(name)) return EditorHostToolResult("Code has no tool named $name.", false)
        val id = coroutineContext[EditorToolCall]?.id ?: UUID.randomUUID().toString()
        val key = beginCall(id, name)
        return agentTools.execute(name, argumentsJson, id, key)
    }

    /** A new message's changes start: only its Undo is offered from now on (the panel's Undo is per message). */
    override fun beginMessage() {
        beginsForTests += 1
        messageUndoCheck?.cancel()
        actionCards.beginMessage()
        messageCards = emptyList()
        commandsChanged = false
        state.undo.value = EditorPanelUndo.None
        state.updatedNote.value = null
    }

    /** The chat let go (the panel closed, the app went to the background): an approval still waiting is a no, run or not. */
    override fun chatDetached() {
        agentTools.broker.denyAll()
        // Senko's cards stay for the person; their waiting calls answer "waiting".
        actionCards.runEnded()
        // The app may go from here (a trip to the background): what changed is written now.
        cards.flushSoon()
    }

    /**
     * However the message ended (done, Stop, an error, a limit, the chat letting go): nothing still waits for an answer,
     * Senko is no longer editing, and the panel's Undo says whether the message's changes can be taken back.
     */
    override fun endMessage(outcome: EditorMessageOutcome) {
        // Nothing of an ended message still waits for an answer; Senko's cards stay for the person.
        agentTools.broker.denyAll()
        actionCards.runEnded()
        if (state.senkoEditing.value) state.senkoEditing.value = false
        followSavedChat()
        refreshMessageUndo()
        outcomesForTests += outcome
    }

    // Cards

    /** The project's chat session now (cards are tagged with it). */
    val chatSessionId: String? get() = chat.vm.value?.let { runCatching { it.activeSessionId }.getOrNull() }

    /** The chat's draft id was saved under a persisted one (its first message): the cards follow it. */
    private fun followSavedChat() {
        val vm = chat.vm.value ?: return
        val draft = runCatching { vm.sessionId }.getOrNull() ?: return
        val saved = runCatching { vm.activeSessionId }.getOrNull() ?: return
        if (draft != saved) cards.retag(draft, saved)
    }

    /** The card key of the call running now for each provider id (calls run one at a time). */
    private val calls = HashMap<String, String>()

    /** A call the host is about to run: its own card key, whatever the provider's id (which can repeat across turns). */
    fun beginCall(providerId: String, name: String): String {
        val key = cards.mint(providerId, name, chatSessionId)
        calls[providerId] = key
        return key
    }

    /** The running call's card key for [providerId], if it began here. */
    fun currentCall(providerId: String): String? = calls[providerId]

    fun endCall(providerId: String) {
        calls.remove(providerId)
    }

    /** Senko's edit landed: its card, and it joins the message's Undo. Senko is editing (for the panel only; typing is never paused). */
    fun landed(key: String, card: CodeDiffCard, live: CodeCardStore.LiveEdit) {
        cards.update(key, chatSessionId) { it.copy(diff = card) }
        cards.setLive(key, live)
        if (key !in messageCards) messageCards = messageCards + key
        if (!state.senkoEditing.value) state.senkoEditing.value = true
    }

    // Language-server start cards (Phase 5 Task 10)

    /**
     * The start cards Senko's questions raised, by the call's card key: made when the call found no running server, or
     * made again restored (inert until Check again) for a card read back from an earlier launch.
     */
    private val serverCards = HashMap<String, com.usesenko.app.code.ui.CodeServerStartCard>()

    enum class ServerCardRaised { RAISED, ALREADY_WAITING, NOT_SET_UP }

    /**
     * A question of Senko's needs [row]'s server, which isn't running: its start card goes on the call's row ([key], the
     * host's own). Nothing is planned or started here: the card waits for the person to open it. One waiting card per
     * server at a time (a model can't pile them up); with no build machine chosen for [language], the row only says where
     * to choose one.
     */
    fun raiseServerCard(key: String, row: com.usesenko.app.code.core.CodeLspServerRow, language: String): ServerCardRaised {
        val waiting = serverCards.values.any { card ->
            card.server == row.server && when (card.phase) {
                com.usesenko.app.code.ui.CodeServerStartCard.Phase.Idle, com.usesenko.app.code.ui.CodeServerStartCard.Phase.Planning,
                com.usesenko.app.code.ui.CodeServerStartCard.Phase.Ready, com.usesenko.app.code.ui.CodeServerStartCard.Phase.Starting -> true
                // A refused card still offers the person a way on (Check again, Check the key), except a changed machine's,
                // which can only be cancelled: that one doesn't hold the next card back.
                is com.usesenko.app.code.ui.CodeServerStartCard.Phase.Refused ->
                    (card.phase as com.usesenko.app.code.ui.CodeServerStartCard.Phase.Refused).refusal != com.usesenko.app.code.core.CodeServerRefusal.MachineChanged
                else -> false
            }
        }
        if (waiting) return ServerCardRaised.ALREADY_WAITING
        val service = workspace?.language
        val machine = service?.machine(language)
        val card = if (machine != null) service.startCard(language, id = key) else null
        if (card == null) {
            cards.update(key, chatSessionId) { it.copy(serverStart = com.usesenko.app.code.senko.cards.CodeServerStartRecord(row.server, row.displayName, language, null)) }
            return ServerCardRaised.NOT_SET_UP
        }
        serverCards[key] = card
        cards.update(key, chatSessionId) {
            it.copy(serverStart = com.usesenko.app.code.senko.cards.CodeServerStartRecord(row.server, row.displayName, language, machine!!.id.toString()))
        }
        return ServerCardRaised.RAISED
    }

    /**
     * Row [key]'s start card: the one this launch made, else one made again from its record, restored (nothing on it acts
     * until the person's Check again plans it anew). Null with no machine (removed, or none chosen).
     */
    fun serverStartCard(key: String): com.usesenko.app.code.ui.CodeServerStartCard? {
        serverCards[key]?.let { return it }
        val record = cards.record(key)?.serverStart ?: return null
        val id = record.machine?.let { runCatching { UUID.fromString(it) }.getOrNull() } ?: return null
        val service = workspace?.language ?: return null
        if (service.closed) return null
        val machine = service.machines.firstOrNull { it.id == id } ?: return null
        val card = com.usesenko.app.code.ui.CodeServerStartCard(service, com.usesenko.app.code.ui.CodeServerStartCard.Purpose.Start, record.server,
            record.serverName, machine, record.language, id = key, restored = true)
        serverCards[key] = card
        return card
    }

    /** Tests: as after a relaunch, the card of [key] is no longer this launch's. */
    internal fun forgetServerCardForTests(key: String) {
        serverCards.remove(key)
    }

    /** A command of this message changed files. */
    fun commandsChangedFiles() {
        commandsChanged = true
    }

    /** Why the panel's Undo is off when one file can't be taken back. */
    val messageUndoUnavailableReason: String get() = text(R.string.code_card_message_undo_off, "You changed a file Senko edited. Undo it file by file.")

    /** Works out the panel's Undo for the latest message's cards. */
    fun refreshMessageUndo() {
        messageUndoCheck?.cancel()
        val keys = messageCards
        messageUndoCheck = scope.launch {
            val undo = CodeMessageUndo.check(keys, this@CodeEditorHost)
            if (keys != messageCards) return@launch
            state.undo.value = undo
            state.updatedNote.value = if (undo != EditorPanelUndo.None && commandsChanged) text(R.string.code_card_commands_stay, "Changes made by commands stay") else null
        }
    }

    /** The panel's Undo: every file of the latest message, or none. Single-shot: a second tap while it runs does nothing. */
    suspend fun undoMessage() {
        if (!cards.begin(MESSAGE_UNDO_KEY)) return
        try {
            if (state.undo.value != EditorPanelUndo.Available) return
            try {
                CodeMessageUndo.undo(messageCards, this)
                state.undo.value = EditorPanelUndo.None
                state.updatedNote.value = null
            } catch (refused: CodeUndoRefused) {
                state.undo.value = EditorPanelUndo.Unavailable(messageUndoUnavailableReason)
            }
        } finally {
            cards.end(MESSAGE_UNDO_KEY)
        }
    }

    /** A diff card's own Undo (also on older messages). Single-shot per card: a second tap while it runs does nothing, and an Undone card stays so. */
    suspend fun undoCard(key: String) {
        val card = cards.record(key)?.diff ?: return
        if (!card.undoable || !cards.begin(key)) return
        try {
            try {
                CodeSenkoUndo.undo(card, key, this)
            } catch (refused: CodeUndoRefused) {
                if (cards.record(key)?.diff?.state != CodeDiffCard.State.UNDONE) {
                    cards.update(key, null) { it.copy(diff = it.diff?.copy(state = CodeDiffCard.State.UNDO_REFUSED, refusal = refused.refusal)) }
                }
            }
        } finally {
            cards.end(key)
        }
        if (key in messageCards) refreshMessageUndo()
    }

    /** Keep: the card is marked reviewed; nothing else changes. */
    fun keepCard(key: String) {
        cards.update(key, null) { record -> if (record.diff?.state == CodeDiffCard.State.APPLIED) record.copy(diff = record.diff.copy(state = CodeDiffCard.State.KEPT)) else record }
    }

    /** Open in Code (at the first change) or Edit (the editor takes the keyboard there). */
    suspend fun openCard(key: String, edit: Boolean) {
        val workspace = workspace ?: return
        val card = cards.record(key)?.diff ?: return
        if (!agentTools.isWritable(card.path)) return
        workspace.show(card.path, CodeSel.caret(CodePos(card.firstLine, 0)))
        workspace.showCode(focus = edit)
    }

    /** The person's Allow or Deny for [request], the one its card shows; ignored unless that is the request waiting. */
    fun answer(request: CodeApprovalRequest, allow: Boolean) = agentTools.broker.answer(request, allow)

    /** Approval cards (by card key) whose row is on screen now: the Senko tab shows the banner for a waiting request whose card isn't. */
    var approvalsOnScreen by mutableStateOf<Set<String>>(emptySet())
        private set

    override var scrollToLatestRequests by mutableStateOf(0)
        private set

    /** The banner's Review on the Senko tab: the transcript goes to its newest row and the waiting card brings its top on screen. */
    fun reviewApproval() {
        scrollToLatestRequests += 1
    }

    fun approvalCard(key: String, onScreen: Boolean) {
        val next = if (onScreen) approvalsOnScreen + key else approvalsOnScreen - key
        if (next != approvalsOnScreen) approvalsOnScreen = next
    }

    /** What the cards' buttons do, on the host (never through a link). */
    val cardActions: CodeCardActions = CodeCardActions(
        waiting = { request -> agentTools.broker.current.value == request },
        busy = { key -> key in cards.busy },
        undoOffered = { key, card -> card.hasHunks || cards.live(key) != null },
        transcript = { id -> cards.transcript(id) },
        answer = { request, allow -> answer(request, allow) },
        open = { key, edit -> scope.launch { openCard(key, edit) } },
        keep = { key -> keepCard(key) },
        undo = { key -> scope.launch { undoCard(key) } },
        accept = { key -> cards.record(key)?.diff?.pendingId?.let { id -> scope.launch { pending.accept(id) } } },
        reject = { key -> cards.record(key)?.diff?.pendingId?.let { id -> pending.reject(id) } },
        approvalShown = { key, shown -> approvalCard(key, shown) },
        reviewSignal = { scrollToLatestRequests },
        checksModel = { key, card -> checksModel(key, card) },
        fixCheck = { run, card -> fixCheck(run, card) },
        serverCard = { key -> serverStartCard(key) },
        action = CodeActionCardActions(
            cards = actionCards,
            openInRun = { command -> openInRun(command) },
            showGit = { showGit() },
            pullRequest = { pullRequestModel() },
        ),
    )

    // Cards' ways out

    /** Open in Run on a command card: the Run tab, showing that command and where it ran. Nothing runs. */
    fun openInRun(card: com.usesenko.app.code.senko.cards.CodeCommandCard) {
        val workspace = workspace ?: return
        val run = workspace.run ?: return
        val target = if (card.target == com.usesenko.app.code.senko.cards.CodeCommandCard.DEVICE_TARGET) com.usesenko.app.code.run.CodeRunTarget.Device
        else runCatching { java.util.UUID.fromString(card.target) }.getOrNull()?.let { com.usesenko.app.code.run.CodeRunTarget.Machine(it) }
            ?: com.usesenko.app.code.run.CodeRunTarget.Device
        run.reveal(com.usesenko.app.code.run.newRunCommand("", card.command, target))
        workspace.phoneTab = com.usesenko.app.code.core.CodePhoneTab.RUN
    }

    /** Push on a made commit's card: the Git tab, where the person pushes. */
    fun showGit() {
        workspace?.phoneTab = com.usesenko.app.code.core.CodePhoneTab.GIT
    }

    /** The pull-request sheet's model for the checked-out branch's github.com remote (the Git tab's), or null. */
    fun pullRequestModel(): com.usesenko.app.code.git.CodePullRequestModel? {
        val git = workspace?.git ?: return null
        val (owner, repo, head) = git.pullRequestTarget ?: return null
        return com.usesenko.app.code.git.CodePullRequestModel(actionCards.github(), owner, repo, head,
            bases = git.branches.filter { !it.remote && it.name != head }.map { it.name }, title = git.history.firstOrNull()?.summary.orEmpty())
    }

    /** Nothing runs while an approval waits: the chat's running bar stays away (the card shows the command). */
    @Composable
    override fun hidesRunningBar(): Boolean = agentTools.broker.current.collectAsState().value != null || actionCards.waiting.isNotEmpty()

    @Composable
    override fun Card(toolUseId: String, name: String, rank: Int): Boolean {
        if (isClosed || session?.isOpen != true) return false
        if (BuildConfig.DEBUG) CodeCardFixtures.record(toolUseId)?.let { fixture ->
            CodeCardRow(toolUseId, fixture, cardActions.withoutActionCards())
            return true
        }
        val (key, record) = cardRecord(toolUseId, name, rank) ?: return false
        CodeCardRow(key, record, cardActions)
        return true
    }

    /** The card key and record a row draws (its call by tool-use id, tool name and rank), or null: today's pill. */
    fun cardRecord(toolUseId: String, name: String, rank: Int): Pair<String, CodeCardRecord>? {
        if (isClosed || session?.isOpen != true) return null
        val key = cards.key(toolUseId, name, rank) ?: return null
        val record = cards.record(key)?.takeIf { !it.isEmpty } ?: return null
        return key to record
    }

    private fun text(@StringRes id: Int, english: String): String = chats?.string(id) ?: english

    // The workspace's hold on the chat

    /**
     * Attaches the chat (the workspace's load, and its ON_START after the app was in the background). Does nothing while
     * it is open, once the workspace closed, or with no chat store.
     */
    suspend fun attach() {
        // The project's cards, read off the main thread before the chat (and its tool calls) can add any.
        cards.load()
        val chats = chats ?: return
        if (closed || chat.isOpen.value) return
        try {
            chat.open { chats.load(chat) ?: throw NoChat() }
        } catch (_: NoChat) {
            // Safe mode or no chat store: the pane keeps its spinner.
        }
        // A close that came while it loaded wins.
        if (closed) chat.close()
        // What was queued when the background stopped the run (a hand-off answered `queued`, the person's own) sends now.
        else if (chat.isOpen.value) chat.vm.value?.resumeQueueIfIdle()
        // The cards of a chat that was deleted go: the project's chat is its newest session (unknown: nothing goes).
        if (!closed) {
            followSavedChat()
            cards.prune(runCatching { chats.newestSessionId(project.documentRef) }.getOrNull(),
                isDraft = ::isDraftSessionId, resolve = ChatViewModelStore::resolvePersistedId)
        }
    }

    /**
     * The app going to the background (the process's ON_STOP) closes the chat, as every editor's does (spec §4.2), but
     * keeps an unsent draft and a held hand-off for the return: the pane stays on screen ([workspaceClosed] lets go).
     */
    fun bindAppBackground(processLifecycle: Lifecycle) {
        unbindBackground?.invoke()
        unbindBackground = chat.closeOnAppBackground(processLifecycle)
    }

    /** The workspace closed (or failed to load): the chat lets go (a running reply ends as a Stop) and the chat list no longer finds this host. */
    fun workspaceClosed() {
        closed = true
        isClosed = true
        checks.values.forEach { it.stop() }
        checks.clear()
        cards.close()
        // An approval still waiting is a no: nothing runs after the project closes.
        agentTools.broker.denyAll()
        actionCards.runEnded()
        unbindBackground?.invoke()
        unbindBackground = null
        chat.close()
        // What a trip to the background kept for the project goes now: an unsent draft, a held hand-off.
        chat.release()
        if (live[project.id]?.get() === this) live.remove(project.id)
    }

    // The panel

    /**
     * Ctrl+K, the palette's Ask Senko and "Ask Senko" in the editor's selection menu: the active tab's selection becomes
     * the chip, and a caret clears a chip left from before (the current file is always in the note, never a chip). Senko
     * comes into view. While a message runs the chip stays as it was sent.
     */
    fun askAboutSelection() {
        val workspace = workspace ?: return
        if (chat.vm.value?.isStreaming?.value != true) setChip(CodeContext.selection(workspace))
        workspace.showSenko()
    }

    /**
     * Problems' "Ask Senko to fix": [diagnostic] goes on the chip ([label] is Senko's own words, "Error on line 41", never
     * the server's text; the message reaches the next request's note only, fenced as data, CodeContext), and Senko comes
     * into view. Nothing is sent and the composer is not filled. While a message runs the chip stays as it was sent.
     */
    fun askToFix(diagnostic: com.usesenko.app.code.core.CodeDiagnostic, label: String) {
        val workspace = workspace ?: return
        if (chat.vm.value?.isStreaming?.value != true) {
            val line = diagnostic.start.line + 1
            setChip(CodeContextChip(CodeContextChip.Kind.DIAGNOSTIC, diagnostic.path, line..line, diagnostic.message, label,
                column = diagnostic.start.col + 1, severity = diagnostic.severity.raw))
        }
        workspace.showSenko()
    }

    // Checks

    /** The live checks of each checks card that has a GitHub repository, by card key; polled while the card shows. */
    private val checks = HashMap<String, CodeChecksModel>()

    /** Where the app's GitHub client comes from (tests pass their own). */
    var gitHub: () -> GitHubClient = { CodeGitHub.client() }

    /** The live checks of the card [key]: made on first ask; null without a GitHub repository, with the project closed, or with Code off. */
    fun checksModel(key: String, card: CodeChecksCard): CodeChecksModel? {
        if (!CodeFeature.isEnabled || isClosed || card.ownerAndRepo == null || !GitHubNames.isBranch(card.branch)) return null
        return checks.getOrPut(key) { CodeChecksModel(actionCards.github(), scope = scope) }
    }

    /**
     * Fix this on a failed check run: the check goes on the panel's chip, its failure text (the run's summary, annotations
     * and the log's end, GitHubClient.failureContext) into the next request's note only, and "Fix the failing check
     * <name>." goes in the composer. Nothing is sent: the person reads it and taps Send (Phase 4 Task 10 ruling). While a
     * message runs only the composer text is set. The saved message holds the "About:" line, never the failure text, which
     * is as untrusted as a file's contents: plain text, fenced in the note.
     */
    suspend fun fixCheck(run: GitHubCheckRun, card: CodeChecksCard) {
        val (owner, repo) = card.ownerAndRepo ?: return
        if (isClosed) return
        val context = runCatching { withContext(Dispatchers.IO) { actionCards.github().failureContext(owner, repo, run) } }
            .getOrElse { if (it is kotlinx.coroutines.CancellationException) throw it; "" }
        if (isClosed) return
        workspace?.showSenko()
        val vm = chat.vm.value ?: return
        if (vm.isStreaming.value) {
            // The chip stays as the running message sent it; the request goes in the composer for later.
            vm.setInputText(fixMessage(checkLabel(run.name)))
            return
        }
        // Only the chip and the composer: the person reads it and sends it (the failure text is the repository's).
        prepareFix(run.name, context)
        vm.setInputText(fixMessage(checkLabel(run.name)))
    }

    /** Puts the check on the chip, its failure text kept for the note, and gives the message to send. */
    fun prepareFix(name: String, context: String): String {
        val label = checkLabel(name)
        setChip(CodeContextChip(CodeContextChip.Kind.CHECK, null, null, context, label))
        return EditorChatSend.outgoingText(fixMessage(label), state.chip.value,
            chats?.string(R.string.editor_chat_about) ?: EditorChatSend.DEFAULT_ABOUT)
    }

    fun fixMessage(label: String): String =
        chats?.string(R.string.code_fix_failing_check)?.let { String.format(it, label) } ?: "Fix the failing check $label." // l10n-ok: tests only; the app passes chats

    /** Puts [chip] on the panel's chip (null clears it). */
    fun setChip(chip: CodeContextChip?) {
        this.chip = chip
        val shown = chip?.let { EditorPanelChip(it.label) }
        if (state.chip.value != shown) state.chip.value = shown
    }

    /** The line under the panel's title: "<file name> · line <n>", or the project's name with no file open. */
    fun refreshContextLine() {
        val tab = workspace?.active
        val number = (tab?.selections?.firstOrNull()?.head?.line ?: 0) + 1
        // Every tab change (each keystroke) asks: the line is built only when the file or the line changed.
        val key = tab?.let { it.path to number }
        if (key == shownPlace && state.contextLine.value.isNotEmpty()) return
        shownPlace = key
        val line = if (tab == null) project.title
        else chats?.contextLine(tab.name, number) ?: "${tab.name} · line $number" // l10n-ok: tests only; the app passes chats
        if (state.contextLine.value != line) state.contextLine.value = line
    }


    private class NoChat : Exception()

    companion object {
        const val KIND = "code"

        /** A check's name as one line of plain text: hidden characters escaped, no line breaks, at most 80 characters. */
        fun checkLabel(name: String): String {
            val line = CodeVisibleText.plain(name).lines().joinToString(" ")
            return if (line.length > 80) line.take(80) + "…" else line
        }

        /** The panel's message Undo, while it runs ([CodeCardStore.busy]). */
        const val MESSAGE_UNDO_KEY = "message-undo"

        /** Hosts of open workspaces, by project: the chat list's route finds an open project's host here. Main thread. */
        private val live = HashMap<CodeProjectId, WeakReference<CodeEditorHost>>()

        /** The open workspace's host for [id], if any. */
        fun live(id: CodeProjectId): CodeEditorHost? = live[id]?.get()
    }
}
