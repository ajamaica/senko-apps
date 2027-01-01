package com.usesenko.app.code.ui

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.BuildConfig
import com.usesenko.app.code.core.CodeAutosave
import com.usesenko.app.code.core.CodeBufferInfo
import com.usesenko.app.code.core.CodeChange
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeFileTreeState
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodeLineCache
import com.usesenko.app.code.core.CodeLiveWorkspaces
import com.usesenko.app.code.core.CodeOpenFile
import com.usesenko.app.code.core.CodePaneSlot
import com.usesenko.app.code.core.CodePanes
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeQuery
import com.usesenko.app.code.core.CodeReplaced
import com.usesenko.app.code.core.CodeSearchHost
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeStateSaver
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.code.core.CodeTabs
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.code.senko.CodeProject
import com.usesenko.app.code.senko.CodeSenkoChats
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What a close is waiting on while unsaved edits are asked about. */
sealed interface CodeCloseRequest {
    data object Project : CodeCloseRequest
    data class Tab(val id: Long) : CodeCloseRequest
}

/** The answer to "unsaved changes" when closing. */
enum class CodeUnsavedChoice {
    /** Writes the buffer over the file (save with force); a failed save keeps everything open. */
    SAVE_MINE,
    /** Closes without saving; the file on disk stays as it is. */
    DISCARD,
    CANCEL,
}

/**
 * One open project's editor: its tabs and their buffers, autosave, recovery copies, and what [editor] shows. It holds
 * the project ([CodeCoordinator.open]) from [load] to [close], and claims it ([CodeLiveWorkspaces]) so no second
 * workspace opens it meanwhile; [load] takes that one hold however often it runs.
 *
 * Typing runs synchronously on the main thread, in order: the editor's `onCommand` → [perform] → SE_COMMAND on the
 * session → the cache and the editor. The engine's slow calls (open, save, recovery copy, rescan) run off the main
 * thread ([offMain]); each answer is checked against the tab when it comes back (same tab, same buffer, the revision
 * it was for), so a late answer never lands on a newer revision or a closed tab. [lifecycleObserver]: ON_STOP flushes
 * autosave, keeps a recovery copy of each tab that can't be saved and records the tabs; the next ON_START checks the
 * open files on disk. Main thread only; [scope] is the workspace's (main thread, never cancelled while a save may run).
 *
 * Phase 3: the workspace owns the project's Senko chat ([senko]): made as the project opens, attached at once (not when
 * its panel first shows, so Senko keeps working in every mode), closed by the app going to the background and
 * attached again on ON_START, and let go as the workspace closes or fails to load. [senkoOpen] only says whether its panel
 * shows.
 * iOS twin: Code/UI/CodeWorkspaceModel.swift.
 */
class CodeWorkspaceModel(
    override val project: CodeProjectId,
    internal val coordinator: CodeCoordinator,
    internal val scope: CoroutineScope,
    autosaveDelayMillis: Long = 2_000,
    val editor: CodeEditorState = CodeEditorState(),
    stateDelayMillis: Long = 500,
    /**
     * Tests only (androidTest passes it; the app never does, so release runs a constant no-op): runs once [load] has
     * opened the project and restored the tabs, before the state is watched.
     */
    private val loadPausedForTests: (suspend () -> Unit)? = null,
    /** Where the engine's slow calls run (tests may hold them). */
    private val offMainDispatcher: CoroutineDispatcher = Dispatchers.IO,
    /**
     * Tests only (debug builds; release never runs it): runs inside ON_STOP's off-main block after the recovery copies
     * and before the saves.
     */
    internal val stopWillSaveForTests: (() -> Unit)? = null,
    /** Where the project's Senko chat comes from (CodeAskLaunch.chats); null: the host is made but its chat never opens. */
    private val senkoChats: CodeSenkoChats? = null,
    /** The app's lifecycle, whose ON_STOP closes the chat (ProcessLifecycleOwner's when null). */
    private val processLifecycle: Lifecycle? = null,
    /** The app's context, for the Run tab's runs and build machines (Phase 4 Task 9c); null: no Run tab model (as Code off). */
    private val appContext: android.content.Context? = null,
    /**
     * Tests only (debug builds; release never calls it): makes the language service over the session (a scripted machine
     * side, the test's machines, clock and background time).
     */
    private val languageForTests: ((CodeSession) -> com.usesenko.app.code.core.CodeLanguageService)? = null,
) : CodeSearchHost {
    var tabSet by mutableStateOf(CodeTabs())
        internal set
    val tabs: List<CodeTab> get() = tabSet.open
    val activeTab: Long? get() = tabSet.active
    /** The project's name now: a rename in the Project menu shows at once. Empty until the project is open. */
    var title by mutableStateOf("")
        internal set
    /** The Files tree. */
    val tree = CodeFileTreeState()
    /** New file, New folder, Rename, Move and Delete, as Files asks about them. */
    internal val filePrompts = CodeFilePrompts()
    /** The mode shown, or under Senko's panel; never SENKO (kept with the project's state). [choose] changes it. */
    var phoneTab by mutableStateOf(CodePhoneTab.CODE)
        private set
    /**
     * Senko's panel is open: its column on wide, or over the stage on phones and where wide has no room for the column
     * (kept with the project's state). A new project opens on it.
     */
    var senkoOpen by mutableStateOf(true)
    /** A mode was chosen ([CodeCommands.followModes] leaves the phone's Search for it). */
    internal var onChoose: () -> Unit = {}
    /** Delete or Remove from recents, chosen in the Project menu and done once the project is let go ([finishLeaving]). */
    internal var removal: CodeRemoval? = null
    /** The project was given a name here ([rename]). */
    internal var renamed = false
    /** The project is let go and what waited for that is done ([leave]): the screen goes. */
    internal var left by mutableStateOf(false)
        private set
    /** What waited couldn't be done: the screen says why, then goes. */
    internal var leaveFailure by mutableStateOf<Throwable?>(null)
        private set
    /** Counts the names the Project menu's field couldn't give: it shows the real one again. */
    internal var renamesRefused by mutableStateOf(0)
    /** Where the project lives and its folder on this device, once it is open. */
    internal var location by mutableStateOf<CodeProjectLocation?>(null)
        private set
    internal var root by mutableStateOf<java.io.File?>(null)
        private set
    /** Wide pane widths and Files hidden (kept with the project's state). */
    var panes by mutableStateOf(CodePanes())
    /** The layout the window has now (the screen sets it); not kept. */
    var layout by mutableStateOf(CodeLayoutMode.PHONE)
    /** Wide, with no room for the Senko column: Senko's panel fills the stage, as on phones. */
    var senkoInMiddle by mutableStateOf(false)
    /** The current branch (`.git/HEAD`), null outside a Git repository. */
    var gitBranch by mutableStateOf<String?>(null)
        private set
    /**
     * Files the saved tabs had that couldn't be opened again (gone, unreadable, refused by the engine): their tabs were
     * dropped (shown once, until dismissed).
     */
    var droppedAtRestore by mutableStateOf(emptyList<String>())
        internal set
    /** Later phases' panes (Phase 4 Git and Run); empty states for now. */
    var gitPane = CodePaneSlot.PLACEHOLDER
    var runPane = CodePaneSlot.PLACEHOLDER
    var loading by mutableStateOf(true)
        private set
    /** The project's Senko chat, from [load] until the workspace closes or fails to load. */
    var senko by mutableStateOf<CodeEditorHost?>(null)
        internal set
    /** The Git tab's model (Phase 4): made when [load] opens the project, while CodeFeature is on; closed with the workspace. */
    var git by mutableStateOf<com.usesenko.app.code.git.CodeGitModel?>(null)
        private set
    /** The Run tab's model (Phase 4 Task 9c): made when [load] opens the project, while CodeFeature is on; closed with the workspace. */
    var run by mutableStateOf<com.usesenko.app.code.run.CodeRunController?>(null)
        private set
    /**
     * The project's language servers and the device's fallback (Phase 5): made when [load] opens the project, while
     * CodeFeature is on; closed with the workspace. Nothing in it plans or starts a server without the person's tap on a
     * start card.
     */
    var language by mutableStateOf<com.usesenko.app.code.core.CodeLanguageService?>(null)
        private set
    /** Word completion's list, while it shows ([wordCompletionAfter]). */
    var words by mutableStateOf<CodeWordSuggestions?>(null)
        internal set
    /** Word completion's ask in flight (debounced). */
    internal var wordJob: Job? = null
    /** The insert of a chosen word: it asks for no words itself. */
    internal var acceptingWord = false
    /** A running server's completion list, while it shows (CodeIntelligence.kt). */
    var completion by mutableStateOf<CodeCompletionShown?>(null)
        internal set
    /** The completion ask (or an accept's resolve) in flight. */
    internal var completionJob: Job? = null
    /** The list's refilter after a typed identifier character (off the main thread). */
    internal var refilterJob: Job? = null
    /** Where the refilter runs (tests hold it). */
    internal var refilterDispatcher: CoroutineDispatcher = Dispatchers.Default
    /** An accepted row waiting for its resolve, bound to where its list was made. */
    internal var pendingAccept: CodePendingAccept? = null
    /** A running server's signature help, while it shows. */
    var signature by mutableStateOf<CodeSignatureShown?>(null)
        internal set
    internal var signatureJob: Job? = null
    /** The Info card, while it shows. */
    var hover by mutableStateOf<CodeHoverShown?>(null)
        internal set
    internal var hoverJob: Job? = null
    /** The open files' diagnostics (a running server's; absent with none). */
    val diagnostics = CodeDiagnosticsModel()
    /** The debounce before a read (never a read itself: a read that started always lands). */
    internal var diagnosticsJob: Job? = null
    /** Bumped only when diagnostics are cleared (no server running): a read still running then lands on nothing. */
    internal var diagnosticsGeneration = 0
    /** A diagnostics read runs (one at a time), and whether another was asked meanwhile (one more follows it). */
    internal var diagnosticsReading = false
    internal var diagnosticsAgain = false
    /** Problems shows (the phone's sheet; on wide windows the panel over the terminal slot, while the editor shows). */
    var problemsShown by mutableStateOf(false)
    // Phase 5 Android-C: navigation, the peek, rename, code actions, format, the lightbulb (CodeNavigation.kt and its neighbours).
    /** The quiet line over the editor (a command with no server, nothing found, not supported). */
    var intelligenceNotice by mutableStateOf<CodeIntelligenceNotice?>(null)
    /** The locations panel (several definitions, references). */
    var locations by mutableStateOf<com.usesenko.app.code.core.CodeLocationsShown?>(null)
    /** This window's back and forward through definitions. */
    val navigation = com.usesenko.app.code.core.CodeNavigationHistory()
    /** Bumped when [navigation] changes (menus read it). */
    var navigationVersion by mutableStateOf(0)
    internal var navigationJob: Job? = null
    internal var travelling = false
    /** The read-only peek of a file outside the project (never a project tab), and whether it is what shows. */
    var peek by mutableStateOf<com.usesenko.app.code.core.CodePeekTab?>(null)
    var peekShown by mutableStateOf(false)
    internal var peekJob: Job? = null
    /** The rename sheet. */
    var renaming by mutableStateOf<CodeRenameModel?>(null)
    /** The code actions (or organize imports) sheet. */
    var codeActions by mutableStateOf<CodeActionsModel?>(null)
    /** A format in flight (one at a time). */
    internal var formatting = false
    /** The gutter's lightbulb, while the caret's line has actions the person can choose. */
    var lightbulb by mutableStateOf<CodeLightbulb?>(null)
    internal var lightbulbAsked: CodeLightbulb? = null
    internal var lightbulbJob: Job? = null
    /** The outline of Senko's waiting changes being worked out ([refreshPendingOutline]). */
    internal var pendingOutlineJob: Job? = null
    /** The attach [load] started (cancelled by a failed load). */
    private var senkoOpening: Job? = null
    /** What a chat-list row asked for (CodeActivity's `tab` extra): [load] shows it over the saved state, once. */
    var startTab: CodePhoneTab? = null
    /** A failure to show (opening a file, a reload, a refused command). */
    var error by mutableStateOf<Throwable?>(null)
    /** A close held back because a tab still has unsaved edits after autosave (changed on disk, or its save failed). */
    var unsaved by mutableStateOf<CodeCloseRequest?>(null)
        private set

    val active: CodeTab? get() = activeTab?.let { id -> tabs.firstOrNull { it.id == id } }
    /** The active tab's notice. */
    val notice: CodeNotice? get() = active?.notice
    /** False for a binary file (an empty state instead) and with no file open. */
    val showsEditor: Boolean get() = !peekShown && (active?.let { it.kind != CodeFileKind.BINARY } ?: false)
    /** Senko's panel, while it is open, is over the stage: on phones, and on wide where its column doesn't fit. */
    val senkoCoversStage: Boolean get() = layout == CodeLayoutMode.PHONE || senkoInMiddle

    /** Shows [mode], which closes Senko's panel where that covers the stage. SENKO opens it instead. */
    fun choose(mode: CodePhoneTab) {
        if (mode == CodePhoneTab.SENKO) senkoOpen = true
        else {
            phoneTab = mode
            if (senkoCoversStage) senkoOpen = false
        }
        onChoose()
    }

    var session: CodeSession? = null
        private set
    internal val caches = HashMap<Long, CodeLineCache>()
    /** Compose state, so the saver sees a change to the recent files alone. */
    internal var state by mutableStateOf(CodeProjectState())
    private var held = false
    private var claimed = false
    private var started = false
    /** True from the first step of [close]: nothing is typed or opened after it. */
    var closed = false
        private set
    private var leftForeground = false
    /** Quick open's answers, newest query only ([quickOpen]). */
    internal var findGeneration = 0
    /** Files a recovery offer made again, empty, because they were gone (Discard removes them again). */
    internal val recreatedForRecovery = HashSet<String>()

    /** Saves [autosaveDelayMillis] after the last command; flushed on ON_STOP, tab close and project close. */
    val autosave = CodeAutosave(scope, autosaveDelayMillis) { saveDirty() }

    /** Writes the state above on every change, once the saved tabs are in: until then nothing records the (still empty) tabs over them. */
    val saver = CodeStateSaver(scope, stateDelayMillis, snapshot = { snapshot() }, write = { coordinator.saveState(it, project) })

    /** ON_STOP and ON_START; the job each one starts is kept in [lifecycleJob] (tests wait for it). */
    val lifecycleObserver = LifecycleEventObserver { _, event ->
        when (event) {
            Lifecycle.Event.ON_STOP -> lifecycleJob = scope.launch(start = CoroutineStart.UNDISPATCHED) { onStopped() }
            Lifecycle.Event.ON_START -> {
                lifecycleJob = scope.launch(start = CoroutineStart.UNDISPATCHED) { onStarted() }
                // Back from the background (whose ON_STOP closed the chat): attached again.
                senko?.let { host -> if (!closed) scope.launch { host.attach() } }
            }
            else -> Unit
        }
    }
    var lifecycleJob: Job? = null
        private set

    /**
     * The app's own lifecycle (ProcessLifecycleOwner's, or the test's), not the Code screen's: another screen of the app
     * over Code is not the background. Past the limit in the background the project's language servers stop (the next
     * start needs a new tap); coming back checks the time away FIRST, before anything queued can reconnect.
     */
    private val appLifecycle: Lifecycle get() = processLifecycle ?: ProcessLifecycleOwner.get().lifecycle
    private val languageObserver = LifecycleEventObserver { _, event ->
        when (event) {
            Lifecycle.Event.ON_STOP -> language?.lifecycleChanged(foreground = false)
            Lifecycle.Event.ON_START -> language?.lifecycleChanged(foreground = true)
            else -> Unit
        }
    }

    init {
        editor.onSelectionChange = { selectionsChanged(it) }
        editor.scopes = { session?.scopes ?: emptyList() }
        editor.onRefused = { failure -> error = CodeFailureException(failure) }
        editor.onPopupKey = { key -> popupKey(key) }
        editor.onPointerRest = { pos, resting -> if (resting && pos != null) showHover(pos, pointer = true) else pointerMoved(pos) }
    }

    /** Tab accepts, ↑ / ↓ move, Esc closes, while a list (or for Esc, the banner or the Info card) shows. */
    private fun popupKey(key: Int): Boolean = when (key) {
        android.view.KeyEvent.KEYCODE_TAB -> popupShowing && acceptSelected()
        android.view.KeyEvent.KEYCODE_DPAD_UP -> popupShowing.also { if (it) moveSelection(-1) }
        android.view.KeyEvent.KEYCODE_DPAD_DOWN -> popupShowing.also { if (it) moveSelection(1) }
        android.view.KeyEvent.KEYCODE_ESCAPE -> dismissPopups()
        else -> false
    }

    /** Runs an engine call off the main thread (its slow part runs without the project lock, senko_code.h "Threads"). */
    internal suspend fun <T> offMain(body: () -> T): Result<T> = withContext(offMainDispatcher) { runCatching(body) }

    /** Run as the close starts (project search stops its job). */
    internal val closing = mutableListOf<() -> Unit>()

    // Lifecycle

    /**
     * Claims and holds the project and reopens the tabs it had, then offers edits recovered from a close that couldn't
     * save them. Runs once: a second call (composition or a recreated activity running it again) returns at once and
     * takes no hold. A failed open is thrown; a project another workspace has open is [CodeFailure.OpenElsewhere].
     */
    suspend fun load() {
        if (started || closed) return
        started = true
        try {
            // A workspace of this project still closing (a finished activity's) finishes first: its final flush and state
            // are what this one loads, and its buffer closes can't reach this one's.
            CodeProjectClosings.awaitNone(project)
            if (closed) return
            if (!CodeLiveWorkspaces.claim(project)) throw CodeFailureException(CodeFailure.OpenElsewhere)
            claimed = true
            val (session, saved) = coordinator.open(project)
            held = true
            if (closed) { release(); return }
            this.session = session
            coordinator.recent(project)?.let { title = it.title; location = it.location }
            root = coordinator.root(project)
            attachSenko()
            if (com.usesenko.app.code.core.CodeFeature.isEnabled) git = makeGit(session)
            if (com.usesenko.app.code.core.CodeFeature.isEnabled && appContext != null) run = makeRun(session, appContext)
            // The catalogue only (no network): no machine is asked anything until the person opens a start card.
            if (com.usesenko.app.code.core.CodeFeature.isEnabled) makeLanguage(session)?.let { service ->
                language = service
                // A server started or stopped, or its diagnostics changed: they are read again (never asked otherwise).
                // The lightbulb follows when the read lands (refreshDiagnostics), never per event.
                service.onDiagnosticsChanged = { refreshDiagnostics() }
                appLifecycle.addObserver(languageObserver)
                service.loadServers()
                if (closed) {
                    appLifecycle.removeObserver(languageObserver)
                    service.close()
                    return
                }
            }
            state = saved
            tree.list = { folder -> session.listDir(folder) }
            tree.load(saved.expandedFolders)
            // The tree's folders are recorded now, so the next foreground reports what changed in them.
            offMain { session.rescan(listOf("") + tree.expanded) }
            val active = saved.activeTab?.let { saved.tabs.getOrNull(it)?.path }
            val restored = saved.tabs.take(MAX_RESTORED_TABS)
            for (tab in restored) {
                if (closed) return
                openTab(tab.path, tab.selections, tab.scrollLine, activate = false, preview = false)
            }
            editTabs { restoreUse(restored.associate { it.path to it.lastUsed }) }
            (active ?: tabs.firstOrNull()?.path)?.let { path -> tabs.firstOrNull { it.path == path }?.let { activate(it.id) } }
            error = null
            offerRecoveries()
            phoneTab = CodeStateSaver.phoneTab(saved)
            senkoOpen = CodeStateSaver.senkoOpen(saved)
            startTab?.let(::choose)
            startTab = null
            panes = CodeStateSaver.panes(saved)
            // Debug builds only: release never runs a test hook, whoever passed one.
            if (BuildConfig.DEBUG) loadPausedForTests?.invoke()
            gitBranch = coordinator.gitBranch(project)
            if (!closed) saver.start(saved)
        } catch (failure: Throwable) {
            // Nothing holds or claims a project whose workspace failed to load, and its chat lets go.
            dropSenko()
            if (language != null) appLifecycle.removeObserver(languageObserver)
            language?.close()
            withContext(NonCancellable) { release() }
            if (claimed) { claimed = false; CodeLiveWorkspaces.release(project) }
            throw failure
        } finally {
            loading = false
            // A row that asked for Senko after the saved state was applied (the load's last steps) still gets it.
            startTab?.let { tab -> if (!closed) choose(tab) }
            startTab = null
        }
    }

    /** Makes the project's chat host and attaches its chat (off the load's path: the load doesn't wait for the chat). */
    private suspend fun attachSenko() {
        if (senko != null) return
        val recent = coordinator.recent(project) ?: return
        val root = coordinator.root(project) ?: return
        if (closed) return
        val host = CodeEditorHost(CodeProject(recent, root), this, senkoChats, session, cardsFolder = coordinator.appDataFolder(project))
        senko = host
        host.refreshContextLine()
        if (senkoChats != null) host.bindAppBackground(processLifecycle ?: ProcessLifecycleOwner.get().lifecycle)
        senkoOpening = scope.launch { host.attach() }
    }

    /** The Git tab's model over this workspace: reloads, saves, opens files and keeps the title's branch in step. */
    private fun makeGit(session: CodeSession): com.usesenko.app.code.git.CodeGitModel {
        val workspace = this
        val host = object : com.usesenko.app.code.git.CodeGitHost {
            override suspend fun foregrounded() { workspace.foregrounded() }
            override suspend fun saveNow() { workspace.saveNow() }
            override suspend fun edit(path: String) {
                workspace.open(path)
                workspace.choose(CodePhoneTab.CODE)
            }
            override fun gitBranchChanged(branch: String?) { workspace.gitBranchChanged(branch) }
        }
        val settings = com.usesenko.app.code.senko.CodeProjectSettingsStore(coordinator.appDataFolder(project).parentFile ?: coordinator.appDataFolder(project))
        return com.usesenko.app.code.git.CodeGitModel(project, com.usesenko.app.code.git.CodeGitClient(session, offMainDispatcher), host, settings, scope,
            io = offMainDispatcher).apply {
            testRemotes = com.usesenko.app.code.core.CodeCoordinator.testRemotesOn()
            // The Git tab's host-key sheet pins and forgets through the same engine actions as Settings › Build machines.
            appContext?.applicationContext?.let { app ->
                hostKeys = com.usesenko.app.code.run.CodeBuildMachineEngine({ com.usesenko.app.code.core.CodeCoordinator.prepareEngine(app) })
            }
        }
    }

    /**
     * The Run tab's model over this workspace: saves through the workspace's Save all, runs on this device only when the
     * runtime sees the project's folder (the Code shell's rule, CodeAgentTools.runtimeRoot), on the workspace's scope.
     */
    private suspend fun makeRun(session: CodeSession, context: android.content.Context): com.usesenko.app.code.run.CodeRunController? {
        val recent = coordinator.recent(project) ?: return null
        val root = coordinator.root(project) ?: return null
        val guestRoot = com.usesenko.app.code.senko.CodeAgentTools.runtimeRoot(CodeProject(recent, root))
        val settings = com.usesenko.app.code.senko.CodeProjectSettingsStore(coordinator.appDataFolder(project).parentFile ?: coordinator.appDataFolder(project))
        val app = context.applicationContext
        return com.usesenko.app.code.run.CodeRunController(
            project, recent.title, guestRoot, settings, com.usesenko.app.code.run.BuildMachineStore.application(app).machines,
            save = { saveForRun() },
            local = com.usesenko.app.code.run.CodeLocalRunner(app),
            engine = com.usesenko.app.code.run.CodeSessionRunEngine(session, app, offMainDispatcher),
            // The runtime's own variables and the person's; never Senko's managed ones (the provider's key).
            variables = {
                com.usesenko.app.sandbox.SandboxKernel.customEnvironment.toMap() +
                    (com.usesenko.app.sandbox.ExecutionCoordinator.envVarRepository ?: com.usesenko.app.data.repository.EnvVarRepository(app)).allAsDict()
            },
            integrations = { com.usesenko.app.data.ServiceIntegration.catalog(app) },
            deviceId = { com.usesenko.app.data.DeviceIdentity.deviceId(app) },
            scope = scope, io = offMainDispatcher,
            skippedNote = { app.getString(com.usesenko.app.R.string.code_run_output_skipped) },
        )
    }

    /** The language service over this workspace's session: the session's own engine calls, the app's machines and background time. */
    private suspend fun makeLanguage(session: CodeSession): com.usesenko.app.code.core.CodeLanguageService? {
        if (BuildConfig.DEBUG) languageForTests?.let { return it(session) }
        val context = appContext ?: return null
        val recent = coordinator.recent(project) ?: return null
        val app = context.applicationContext
        val machines = com.usesenko.app.code.run.BuildMachineStore.application(app).machines
        return com.usesenko.app.code.core.CodeLanguageService(project, recent.title, com.usesenko.app.code.core.CodeSessionLspBackend(session),
            com.usesenko.app.code.senko.CodeProjectSettingsStore(coordinator.appDataFolder(project).parentFile ?: coordinator.appDataFolder(project)),
            machinesSource = { machines.value }, machineChanges = machines,
            deviceId = { com.usesenko.app.data.DeviceIdentity.deviceId(app) },
            holder = com.usesenko.app.code.core.CodeLspKeepAwake.holder(app), io = offMainDispatcher)
    }

    /** Save all before a run: true when every open file is saved afterwards. */
    internal suspend fun saveForRun(): Boolean {
        if (closed) return false
        editor.discardComposing()
        keepEditorState()
        val saved = runCatching { saveNow() }.isSuccess
        return saved && tabs.none { it.dirty }
    }

    /** The Git tab switched branches (or committed): the title's branch follows. */
    fun gitBranchChanged(branch: String?) {
        if (gitBranch != branch) gitBranch = branch
    }

    /** The chat lets go (a running reply ends as a Stop) and the host goes. */
    private fun dropSenko() {
        senkoOpening?.cancel()
        senkoOpening = null
        senko?.workspaceClosed()
        senko = null
    }

    /** Brings Senko's chat into view: its panel over the stage, or its column. */
    fun showSenko() { senkoOpen = true }

    /**
     * ✕: saves what is pending, then closes, unless a tab is still dirty (a file changed on disk, a save that failed):
     * then nothing closes and [unsaved] asks. True when the project closed.
     */
    suspend fun requestClose(): Boolean {
        if (closed) return true
        editor.discardComposing()
        keepEditorState()
        runCatching { autosave.flush() }
        if (tabs.any { it.dirty }) {
            unsaved = CodeCloseRequest.Project
            return false
        }
        close(answered = true)
        return true
    }

    /** The answer to [unsaved]. True when the held-back close went ahead. */
    suspend fun resolveUnsaved(choice: CodeUnsavedChoice): Boolean {
        val request = unsaved ?: return false
        unsaved = null
        when (choice) {
            CodeUnsavedChoice.CANCEL -> return false
            CodeUnsavedChoice.SAVE_MINE -> {
                // By id, looked up again after every save: a save's rescan can close other tabs.
                for (id in tabs.map { it.id }) {
                    val tab = tabSet.indexOf(id)?.let { tabs[it] } ?: continue
                    if (tab.dirty && covers(request, tab)) save(id, force = true)
                }
                // A save that failed again keeps everything open, with its banner.
                if (tabs.any { it.dirty && covers(request, it) }) return false
            }
            // Nothing pending may save a discarded tab (a failed save stays pending; the folder may be writable now).
            CodeUnsavedChoice.DISCARD -> {
                if (request == CodeCloseRequest.Project) autosave.cancel()
                // Only the edits the dialog was about: recovered edits elsewhere still wait for their own answer.
                for (tab in tabs.filter { it.dirty && covers(request, it) && it.notice != CodeNotice.Recovered }) {
                    coordinator.removeRecoveryNow(tab.path, project)
                }
            }
        }
        when (request) {
            CodeCloseRequest.Project -> close(answered = true)
            is CodeCloseRequest.Tab -> removeTab(request.id)
        }
        return true
    }

    /** After a close: does what waited for it, then the screen goes ([left], or [leaveFailure] to read first). */
    internal suspend fun leave() {
        runCatching { finishLeaving() }.onSuccess { left = true }.onFailure { leaveFailure = it }
    }

    private fun covers(request: CodeCloseRequest, tab: CodeTab) = request !is CodeCloseRequest.Tab || request.id == tab.id

    /**
     * Records the tabs, closes the buffers and lets the project go. Idempotent. A close nobody answered (the activity
     * finished without ✕: its ViewModel cleared) keeps every buffer whose edits couldn't be saved open in the engine, so
     * the next workspace of the project takes them back ([load]), and writes a recovery copy of each in app data for a
     * process that dies first. Through ✕ or the unsaved-changes dialog ([answered]), the person already chose. Runs to
     * its end even when its caller is cancelled.
     */
    suspend fun close(answered: Boolean = false) {
        if (closed) return
        closed = true
        // The Git tab's job stops with the project.
        git?.close()
        // A run on this device stops now; a build machine's job is cancelled.
        run?.close()
        // Its language servers stop, and a plan or start under way comes to nothing (a start that comes back is stopped).
        if (language != null) appLifecycle.removeObserver(languageObserver)
        language?.close()
        dismissPopups()
        closeIntelligence()
        diagnosticsJob?.cancel()
        diagnostics.set(null)
        // The chat lets go first: a running reply ends as a Stop.
        senkoOpening?.cancel()
        senko?.workspaceClosed()
        // Nothing more is typed in from here: the editor takes no keys while the last saves run.
        editor.readOnly = true
        closing.forEach { runCatching { it() } }
        val closing = CodeProjectClosings.begin(project)
        try {
            withContext(NonCancellable) { closeNow(answered) }
        } finally {
            CodeProjectClosings.end(project, closing)
            if (claimed) { claimed = false; CodeLiveWorkspaces.release(project) }
        }
    }

    private suspend fun closeNow(answered: Boolean) {
        editor.discardComposing()
        keepEditorState()
        runCatching { autosave.flush() }
        if (!answered) writeRecoveries(tabs.filter { it.dirty && it.buffer != 0L })
        saver.stop()
        session?.let { session ->
            tabs.filter { it.buffer != 0L && (answered || !it.dirty) }.forEach { tab -> runCatching { session.close(tab.buffer) } }
        }
        caches.clear()
        editor.cache = null
        release()
    }

    private suspend fun release() {
        if (!held) return
        held = false
        runCatching { coordinator.close(project) }
    }

    /**
     * ON_STOP, off the main thread as one block with no other hop: first a recovery copy of every dirty tab (so a kill
     * during the saves loses nothing), then the saves autosave would make; then, back on the main thread, the answers
     * are applied (a saved tab's copy goes) and the tabs are recorded.
     */
    private suspend fun onStopped() {
        leftForeground = true
        keepEditorState()
        val session = session
        if (session != null && !closed) {
            val dirty = tabs.filter { it.dirty && it.buffer != 0L && it.kind == CodeFileKind.TEXT && it.notice != CodeNotice.Recovered }
            val saving = dirty.filter { it.notice != CodeNotice.DiskChanged && it.notice != CodeNotice.DeletedOnDisk }
            val coordinator = coordinator
            val project = project
            val results = withContext(offMainDispatcher) {
                for (tab in dirty) {
                    runCatching { session.saveCopy(tab.buffer, coordinator.recoveryFileNow(tab.path, project)) }
                        .onFailure { Log.w(TAG, "recovery copy failed: ${it.javaClass.simpleName}") }
                }
                if (BuildConfig.DEBUG) stopWillSaveForTests?.invoke()
                saving.map { tab -> Triple(tab.id, tab.buffer, runCatching { session.save(tab.buffer, false) }) }
            }
            for ((id, buffer, result) in results) applySave(id, buffer, result)
        }
        saver.flush()
    }

    /** ON_START after a stop: the open files are checked on disk. */
    private suspend fun onStarted() {
        if (!leftForeground) return
        leftForeground = false
        foregrounded()
    }

    suspend fun flush() = autosave.flush()

    /** Ctrl+S and Try again: saves every dirty text tab now, whether or not autosave has anything pending. */
    suspend fun saveNow() = autosave.flush(force = true)

    /**
     * Reads the open files' folders and the tree's folders again (SE_RESCAN, off the main thread): a clean tab whose
     * file changed reloads keeping its caret line; a dirty one asks ([CodeNotice.DiskChanged]); a deleted file's clean
     * tab closes and a dirty one stays ([CodeNotice.DeletedOnDisk]). Tree folders that changed list again.
     */
    suspend fun foregrounded(): List<CodeChange> {
        val session = session ?: return emptyList()
        if (closed) return emptyList()
        keepEditorState()
        val folders = (tabs.filter { it.kind != CodeFileKind.BINARY }.map { it.folder } + tree.expanded + "").distinct()
        val changes = offMain { session.rescan(folders) }.getOrNull() ?: return emptyList()
        if (closed) return changes
        absorb(changes)
        return changes
    }

    // Tabs

    /**
     * Opens [path] in a tab, or shows the tab it already has. A [preview] tab is replaced by the next preview; one opened
     * otherwise (or opened again so) is pinned. Past [CodeTabs.LIMIT], the least recently used clean tab other than the
     * active one closes (its buffer too); when every other tab has unsaved edits, nothing opens and [error] says why.
     * The file is read off the main thread.
     */
    suspend fun open(path: String, preview: Boolean = false) {
        openTab(path, null, 0, activate = true, preview = preview)
    }

    /** [open] from a tap: runs on the workspace's scope. */
    fun openLater(path: String, preview: Boolean = false, then: () -> Unit = {}) {
        scope.launch { open(path, preview); then() }
    }

    /** A double tap on a tab (or an edit in it) keeps it open when the next preview opens. */
    fun pin(id: Long) = editTabs { pin(id) }

    /** True when [path] has a tab afterwards. */
    internal suspend fun openTab(path: String, selections: List<CodeSel>?, scrollLine: Int, activate: Boolean, preview: Boolean): Boolean {
        tabs.firstOrNull { it.path == path }?.let { existing ->
            if (!preview) pin(existing.id)
            if (activate) activate(existing.id)
            return true
        }
        val session = session ?: return false
        if (closed) return false
        val result = offMain { session.open(path) }
        val info = result.getOrElse { failure ->
            if (closed) return false
            Log.w(TAG, "open failed: ${failure.javaClass.simpleName}")
            // Restoring (the only open that doesn't activate): the tab is dropped, with a notice.
            if (!activate) droppedAtRestore = droppedAtRestore + path
            else {
                state = state.copy(recentFiles = state.recentFiles - path)
                error = failure
            }
            return false
        }
        if (closed) {
            if (tabs.none { it.buffer == info.buffer }) runCatching { session.close(info.buffer) }
            return false
        }
        // Another open of the same file (a double tap) made its tab meanwhile: show that one.
        tabs.firstOrNull { it.path == info.path }?.let { existing ->
            if (existing.buffer != info.buffer && tabs.none { it.buffer == info.buffer }) runCatching { session.close(info.buffer) }
            if (activate) activate(existing.id)
            return true
        }
        if (activate) keepEditorState()
        val before = tabSet
        val id = editTabs { open(info.path, preview) }
        if (id == null) {
            if (tabs.none { it.buffer == info.buffer }) runCatching { session.close(info.buffer) }
            if (activate) error = CodeTabLimitException()
            return false
        }
        if (!activate) editTabs { active = before.active }
        closeBuffers(droppedSince = before)
        val index = tabSet.indexOf(id) ?: return false
        adopt(info, index, selections ?: listOf(CodeSel.caret(CodePos(0, 0))), scrollLine)
        if (activate) {
            remember(info.path)
            bindEditor()
        }
        rescanFolder(info.path, session)
        return true
    }

    /**
     * A tab takes the buffer the engine opened for it. A buffer that already had unsaved edits (a close that kept them
     * in the engine) shows them as unsaved, with the notice it needs.
     */
    private fun adopt(info: CodeBufferInfo, index: Int, selections: List<CodeSel>, scrollLine: Int) {
        val session = session ?: return
        val id = tabs[index].id
        update(index) {
            it.copy(buffer = info.buffer, revision = info.revision, kind = info.kind, language = info.language,
                dirty = info.dirty, selections = selections, scrollLine = scrollLine, notice = notice(info))
        }
        if (info.kind == CodeFileKind.BINARY) caches.remove(id) else caches[id] = CodeLineCache(session, info.buffer, info.lineCount)
        if (info.dirty && info.kind == CodeFileKind.TEXT) {
            update(index) { it.copy(preview = false) }
            // Gone from disk: Save writes it again. Otherwise autosave tries it (a file changed on disk then asks).
            val tab = tabs[index]
            val listed = runCatching { session.listDir(tab.folder) }.getOrNull()
            if (listed != null && listed.none { it.path == tab.path }) update(index) { it.copy(notice = CodeNotice.DeletedOnDisk) }
            else autosave.touched()
        }
    }

    /**
     * The folder's first rescan records it; a later one (another tab there) reports what changed since. The file itself
     * was just read or written, so its own change is skipped.
     */
    internal suspend fun rescanFolder(path: String, session: CodeSession) {
        val folder = path.substringBeforeLast('/', "")
        val changes = offMain { session.rescan(listOf(folder)) }.getOrNull() ?: return
        if (!closed) absorb(changes, saved = path)
    }

    /** Runs [change] on a copy of the tabs and publishes it. */
    internal inline fun <T> editTabs(change: CodeTabs.() -> T): T {
        val next = tabSet.copy()
        val result = next.change()
        tabSet = next
        // The panel's context line follows the active tab and its cursor.
        senko?.refreshContextLine()
        return result
    }

    /**
     * Closes the engine buffers of tabs that [tabSet] dropped since [before] (a replaced preview, the tab limit, a
     * deleted file).
     */
    internal fun closeBuffers(droppedSince: CodeTabs) {
        val open = tabs.map { it.id }.toSet()
        for (tab in droppedSince.open) {
            if (tab.id in open) continue
            caches.remove(tab.id)
            if (tab.buffer != 0L) session?.let { runCatching { it.close(tab.buffer) } }
        }
        if (droppedSince.active != tabSet.active) bindEditor()
        // A closed tab's diagnostics leave the counts and Problems at once.
        showDiagnosticMarks()
    }

    fun activate(id: Long) {
        if (tabs.none { it.id == id }) return
        // A project tab's tap while the peek shows: the peek hides (it stays in the strip).
        hidePeek()
        keepEditorState()
        dismissPopups()
        editTabs { activate(id) }
        bindEditor()
    }

    /** Closes a tab after saving it; a tab still dirty after autosave isn't closed and [unsaved] asks. True when closed. */
    suspend fun closeTab(id: Long): Boolean {
        if (tabs.none { it.id == id }) return true
        if (activeTab == id) editor.discardComposing()
        runCatching { autosave.flush() }
        if (tabs.firstOrNull { it.id == id }?.dirty == true) {
            unsaved = CodeCloseRequest.Tab(id)
            return false
        }
        removeTab(id)
        return true
    }

    private fun removeTab(id: Long) {
        val before = tabSet
        // A closed tab's report is no longer waited for by Senko's lsp_diagnostics (Phase 5 Task 10).
        tabs.firstOrNull { it.id == id }?.path?.let { language?.fileClosed(it) }
        editTabs { close(id) }
        closeBuffers(droppedSince = before)
    }

    /** Recently opened files, newest first: quick open lists them first when its field is empty. */
    val recentFiles: List<String> get() = state.recentFiles

    private fun remember(path: String) {
        val files = (listOf(path) + (state.recentFiles - path)).take(MAX_RECENT_FILES)
        if (files == state.recentFiles) return
        state = state.copy(recentFiles = files)
    }

    // The editor

    internal fun bindEditor() {
        val tab = active
        val cache = tab?.let { caches[it.id] }
        // Another tab (opened, closed, switched to by any path): what showed or waited for the old one goes with it.
        if (editor.cache !== cache) dismissPopups()
        if (closed || tab == null || cache == null) {
            editor.bind(null, readOnly = true)
            clearLightbulb()
            return
        }
        editor.bind(cache, readOnly = !editable(tab), selections = tab.selections, label = tab.name, scrollLine = tab.scrollLine)
        showDiagnosticMarks()
        lightbulbSoon()
    }

    /** A text tab takes typing unless its recovered edits wait for an answer. */
    internal fun editable(tab: CodeTab) = tab.kind == CodeFileKind.TEXT && tab.notice != CodeNotice.Recovered

    /** The editor's selections and first line, kept in the active tab. */
    internal fun keepEditorState() {
        val index = activeIndex ?: return
        if (editor.cache !== caches[tabs[index].id] || editor.cache == null) return
        update(index) { it.copy(selections = editor.selections, scrollLine = editor.firstVisibleLine) }
    }

    private fun selectionsChanged(selections: List<CodeSel>) {
        // The caret left the word being completed: the list closes.
        words?.let { shown -> if (selections.size != 1 || selections.first().head != shown.end) dismissWords() }
        // A server's list, a pending accept, the banner and the Info card follow the caret (CodeIntelligence.kt).
        intelligenceCaretMoved(selections)
        val index = activeIndex ?: return
        if (editor.cache !== caches[tabs[index].id] || tabs[index].selections == selections) return
        update(index) { it.copy(selections = selections) }
        lightbulbSoon()
    }

    internal val activeIndex: Int? get() = activeTab?.let { id -> tabs.indexOfFirst { it.id == id }.takeIf { it >= 0 } }

    internal inline fun update(index: Int, change: (CodeTab) -> CodeTab) {
        editTabs { this[index] = change(this[index]) }
    }

    // Commands

    /**
     * One committed command, run in the engine now; the editor shows the answer before this returns. Nothing runs once
     * the workspace is closing; a refusal (a paste over the engine's limit) says why.
     */
    fun perform(command: CodeEditorCommand) {
        // The peek of a file outside the project takes no edits (and the project tab behind it none while it shows).
        if (closed || peekShown) return
        val session = session ?: return
        val index = activeIndex ?: return
        val tab = tabs[index]
        if (!editable(tab)) return
        val cache = caches[tab.id] ?: return
        // Return and Tab accept the selected row only while a list made for this revision and caret shows; otherwise
        // (no list, or one out of date, which closes) they are the editor's own.
        if (!acceptingWord && popupShowing && (command == CodeCommand.Named.NEW_LINE || command == CodeCommand.Named.INSERT_TAB ||
                command == CodeCommand.Insert("\t")) && acceptSelected()) return
        // Any command ends an accept waiting for its resolve.
        cancelPendingAccept()
        var revision = tab.revision
        fun request() = CodeCommandRequest(tab.buffer, revision, editor.selections, command)
        val result = try {
            try {
                session.command(request())
            } catch (stale: CodeFailureException) {
                if (stale.failure != CodeFailure.Stale) throw stale
                // Something else changed the buffer (a project replace): take its revision and try once more.
                val info = session.info(tab.buffer)
                revision = info.revision
                cache.reset(info.lineCount)
                editor.documentChanged()
                session.command(request())
            }
        } catch (failure: Exception) {
            // Nothing changed; say why.
            Log.w(TAG, "command refused: ${failure.javaClass.simpleName}")
            error = failure
            dismissWords()
            return
        }
        val changed = result.changed
        if (changed != null) cache.apply(changed)
        // An edit keeps a preview tab open.
        update(index) {
            it.copy(revision = result.revision, selections = result.selections, dirty = it.dirty || changed != null,
                preview = it.preview && changed == null,
                notice = if (changed != null && it.notice == CodeNotice.SaveFailed) null else it.notice)
        }
        editor.engineChanged(result.selections, changed)
        if (changed != null) autosave.touched()
        intelligenceAfter(command)
        lightbulbSoon()
    }

    fun undo(): Boolean = history(redo = false)

    fun redo(): Boolean = history(redo = true)

    /** Engine undo or redo: only the lines the step changed are read again, and the caret goes where the step ended. */
    private fun history(redo: Boolean): Boolean {
        if (closed) return false
        val session = session ?: return false
        val index = activeIndex ?: return false
        val tab = tabs[index]
        if (!editable(tab)) return false
        val cache = caches[tab.id] ?: return false
        editor.discardComposing()
        dismissPopups()
        return try {
            val result = if (redo) session.redo(tab.buffer, tab.revision, user = true) else session.undo(tab.buffer, tab.revision, user = true)
            val info = session.info(tab.buffer)
            update(index) { it.copy(revision = result.revision, dirty = info.dirty, selections = result.selections) }
            val changed = result.changed
            if (changed != null) cache.apply(changed) else cache.reset(info.lineCount)
            if (editor.cache === cache) {
                if (changed == null) editor.documentChanged()
                editor.engineChanged(result.selections, changed)
            }
            autosave.touched()
            lightbulbSoon()
            true
        } catch (failure: Exception) {
            false
        }
    }

    /**
     * Saves the dirty tabs, then reads the open files' folders again: a clean tab whose file changed on disk reloads, so
     * the search and a replace in it see the same text.
     */
    override suspend fun flushForSearch() {
        runCatching { autosave.flush() }
        foregrounded()
    }

    override fun reloadReplaced(paths: List<String>) {
        val session = session ?: return
        for (index in tabs.indices) {
            val tab = tabs[index]
            if (tab.path !in paths || tab.buffer == 0L) continue
            val info = runCatching { session.info(tab.buffer) }.getOrNull() ?: continue
            if (info.revision == tab.revision) continue
            update(index) { it.copy(revision = info.revision, dirty = info.dirty, preview = false) }
            caches[tab.id]?.reset(info.lineCount)
            if (tab.id == activeTab) editor.documentChanged()
            autosave.touched()
        }
    }

    override val openFiles: Map<String, CodeOpenFile>
        get() = tabs.filter { it.buffer != 0L && it.kind != CodeFileKind.BINARY }
            .associate { it.path to CodeOpenFile(it.revision, it.dirty, editable(it)) }

    override fun replaceOpen(query: CodeQuery, replacement: String, files: List<String>): List<CodeReplaced> {
        if (closed) codeFailNotOpen()
        val session = session ?: codeFailNotOpen()
        // A tab that takes no edits (read-only, recovered edits waiting for an answer) is refused, never replaced in.
        if (tabs.any { it.path in files && !editable(it) }) throw CodeFailureException(CodeFailure.ReadOnly)
        if (active?.path in files) editor.discardComposing()
        val changed = session.replaceAll(query, replacement, files)
        // Each changed tab takes its new revision and shows the new text, unsaved: only the lines that changed are read again.
        for (change in changed) {
            val buffer = change.buffer ?: continue
            val index = tabs.indexOfFirst { it.buffer == buffer }.takeIf { it >= 0 } ?: continue
            update(index) { it.copy(revision = change.revision, dirty = true, preview = false) }
            val cache = caches[tabs[index].id]
            val lines = change.changed
            if (lines != null) cache?.apply(lines) else runCatching { session.info(buffer) }.getOrNull()?.let { cache?.reset(it.lineCount) }
            if (tabs[index].id == activeTab) {
                if (lines != null) editor.engineChanged(editor.selections, lines) else editor.documentChanged()
            }
        }
        if (changed.any { it.buffer != null }) autosave.touched()
        return changed
    }

    private fun codeFailNotOpen(): Nothing = throw CodeFailureException(CodeFailure.NotOpen)

    internal fun join(folder: String, name: String) = if (folder.isEmpty()) name else "$folder/$name"

    /** A name for one entry: not empty, no slash or NUL, not `.` or `..`. */
    internal fun isEntryName(name: String) = name.isNotEmpty() && '/' !in name && '\u0000' !in name && name != "." && name != ".."

    internal fun notice(info: CodeBufferInfo): CodeNotice? = when (info.kind) {
        CodeFileKind.TEXT -> null
        CodeFileKind.READ_ONLY -> CodeNotice.readOnly(info.readOnlyReason)
        CodeFileKind.BINARY -> CodeNotice.Binary
    }

    companion object {
        const val MAX_RESTORED_TABS = 16
        const val MAX_RECENT_FILES = 20
        internal const val TAG = "CodeEditor"
    }
}
