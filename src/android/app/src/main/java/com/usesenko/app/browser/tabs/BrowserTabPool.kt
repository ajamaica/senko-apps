package com.usesenko.app.browser

import android.content.Context
import android.os.Message
import android.webkit.WebView
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.ui.browser.BrowserInputResolver
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.io.File
import java.util.Date

/** Where a checkout card's page opens ([BrowserTabPool.checkoutTab]). */
sealed interface CheckoutTabChoice {
    /** The selected tab already shows the shop: it stays as it is. */
    data class Keep(val id: Int) : CheckoutTabChoice
    data class Select(val id: Int) : CheckoutTabChoice
    data object OpenNew : CheckoutTabChoice
    data object LoadInSelected : CheckoutTabChoice
}

/** Session browser ownership, tab selection, and persisted display preferences. */
class BrowserTabPool(private val context: Context) {
    companion object {
        const val MAX_TABS = 3
        internal const val TAB_BUSY_WAIT_MS = 60_000L
        const val DEFAULT_IDLE_TIMEOUT_MINUTES = 15
        const val PREF_IDLE_TIMEOUT_MINUTES = "idle_timeout_minutes"
        const val MIN_IDLE_TIMEOUT_MINUTES = 1
        const val MAX_IDLE_TIMEOUT_MINUTES = 240
        const val PREF_GLOBAL_VIEWPORT_WIDTH = "browser_custom_viewport_width"
        const val PREF_GLOBAL_VIEWPORT_HEIGHT = "browser_custom_viewport_height"
        /** The actions the pool does itself, on no tab's page. */
        private val POOL_ACTIONS = setOf(BrowserAction.LIST_TABS, BrowserAction.CLOSE_TAB, BrowserAction.NEW_TAB, BrowserAction.SET_VIEWPORT)

        fun middleTruncated(name: String, head: Int = 22, tail: Int = 10): String =
            if (name.length <= head + tail + 1) name else name.take(head) + "…" + name.takeLast(tail)

        /**
         * The page a tab is on or on its way to. [live] is the web view's own address, which already names a page [current]
         * (the last page that finished) doesn't yet. [requested] is only for a tab with no page at all: it isn't updated
         * when a link or a redirect moves the tab on.
         */
        internal fun tabAddress(live: String?, requested: String?, current: String): String =
            live?.ifBlank { null } ?: requested?.ifBlank { null } ?: current

        /**
         * The tab for a page on [host] (contract: src/shared/blocks/README.md, `openInBrowser`): the selected tab when it
         * is on that host, else the first one in [tabs] (id to address) that is, so the cart's own tab is kept; else a new
         * tab, or the selected one when no more can open. Whole hosts are compared, without case or port.
         */
        fun checkoutTab(host: String, selected: Int?, tabs: List<Pair<Int, String>>, canOpenTab: Boolean): CheckoutTabChoice {
            val onHost = tabs.filter { (_, url) -> BrowserInputResolver.host(url)?.equals(host, ignoreCase = true) == true }.map { it.first }
            return when {
                selected != null && selected in onHost -> CheckoutTabChoice.Keep(selected)
                onHost.isNotEmpty() -> CheckoutTabChoice.Select(onHost.first())
                canOpenTab -> CheckoutTabChoice.OpenNew
                else -> CheckoutTabChoice.LoadInSelected
            }
        }
    }

    data class Tab(
        val id: Int, val manager: BrowserUseManager, var inUse: Boolean = false,
        var lastActivityDate: Date = Date(), var needsInitialBlankPage: Boolean = false,
        var inUseGraceJob: Job? = null,
        /** In the constructor so the copy [releaseTabs] makes keeps the same one. */
        val activity: BrowserAgentActivity = BrowserAgentActivity(),
    ) {
        /** The person touched the page: it is theirs, and in use. */
        fun personTouched() {
            activity.personTouched()
            lastActivityDate = Date()
        }
    }
    data class DownloadUiState(val filename: String, val progress: Float)
    enum class DownloadState { DOWNLOADING, COMPLETED, FAILED }
    data class DownloadEntry(
        val id: Long, val filename: String, val destination: File?, val bytesDone: Long,
        val totalBytes: Long, val state: DownloadState, val failureReason: String? = null,
        val startedAt: Long, val seen: Boolean = false,
    )

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val preferences = context.getSharedPreferences("browser_prefs", Context.MODE_PRIVATE)
    private val tabState = MutableStateFlow<List<Tab>>(emptyList())
    private val selection = MutableStateFlow(0)
    private val profile = MutableStateFlow(UserAgentProfile.MOBILE_CHROME)
    private val globalWidth = MutableStateFlow(preferences.getInt(PREF_GLOBAL_VIEWPORT_WIDTH, 0).coerceAtLeast(0))
    private val globalHeight = MutableStateFlow(preferences.getInt(PREF_GLOBAL_VIEWPORT_HEIGHT, 0).coerceAtLeast(0))
    private val localWidth = MutableStateFlow(0)
    private val localHeight = MutableStateFlow(0)
    val tabs: StateFlow<List<Tab>> = tabState.asStateFlow()
    val selectedTabId: StateFlow<Int> = selection.asStateFlow()
    val currentUserAgentProfile: StateFlow<UserAgentProfile> = profile.asStateFlow()
    val customViewportWidth: StateFlow<Int> = globalWidth.asStateFlow()
    val customViewportHeight: StateFlow<Int> = globalHeight.asStateFlow()
    val sessionViewportWidth: StateFlow<Int> = localWidth.asStateFlow()
    val sessionViewportHeight: StateFlow<Int> = localHeight.asStateFlow()
    /**
     * Set while a visible browser lends this pool to Ask Senko: a `navigate` with no `tab_id` drives the front tab
     * (like the shell's `singleTab`) instead of acquiring or opening an agent tab.
     */
    @Volatile var followsVisibleTab = false
    /** Set by [showCheckout]; while it is, no Senko action runs here ([execute]). */
    val checkoutHold = CheckoutHold()
    val isAgentBusy: Boolean get() = tabState.value.any { it.inUse }
    val activeManager: BrowserUseManager? get() = (tabState.value.find { it.id == selection.value } ?: tabState.value.firstOrNull())?.manager
    val idleTimeoutMinutes: Int get() = preferences.getInt(PREF_IDLE_TIMEOUT_MINUTES, DEFAULT_IDLE_TIMEOUT_MINUTES).coerceIn(MIN_IDLE_TIMEOUT_MINUTES, MAX_IDLE_TIMEOUT_MINUTES)
    private val viewportLock = Mutex()
    private val allocationLock = Mutex()
    private var nextId = 0
    private var session: String? = null
    private var customAgent: String? = null
    private val savedURLs = linkedMapOf<Int, String>()
    /** One Senko action at a time per tab; the confirmation is asked inside it ([BrowserTabLanes]). */
    private val lanes = BrowserTabLanes(TAB_BUSY_WAIT_MS)
    /**
     * Asks the user before Senko submits, pays, runs a script or sends data ([BrowserActionGuard]), for every Senko-driven
     * [execute]: the chat tool, background runs and the shell. The user's own (*FromUI) actions never ask.
     */
    @Volatile var confirmer: BrowserActionConfirmer = BrowserActionGuard.offloadConfirmer(context)
    /**
     * Whether a script may run in a chat outside the Browser's own, for the chat session given: the "Website scripts"
     * permission row. Null when nobody answered the ask. Tests replace it.
     */
    internal var scriptPermission: suspend (String) -> Boolean? = { chat ->
        val title = LocaleWrap.localized(context.applicationContext).getString(R.string.perm_tool_browser_script)
        OffloadPermissionManager.ask(OffloadPermissionManager.BROWSER_SCRIPT_TOOL, title, chat)
    }
    /** Reads a click's or Enter's submit intent on the tab's page; tests replace it. */
    internal var submitIntentReader: suspend (BrowserUseManager, BrowserActionInput) -> BrowserSubmitIntent? = { manager, input -> manager.submitIntent(input) }

    /** A new tab's page; tests replace it. */
    internal var newManager: () -> BrowserUseManager = { BrowserUseManager(WebView(context), profile.value, { session }, context.applicationContext) }

    init {
        // The browser preferences sheet saves these; new tabs must start with the user's choice.
        preferences.getString("user_agent_profile", null)
            ?.let { name -> runCatching { UserAgentProfile.valueOf(name) }.getOrNull() }
            ?.let { profile.value = it }
        customAgent = preferences.getString("custom_user_agent", null)?.ifEmpty { null }
        scope.launch {
            while (isActive) {
                delay(60_000)
                withContext(Dispatchers.Main) { evictIdleTabs() }
            }
        }
    }

    fun setIdleTimeoutMinutes(minutes: Int) {
        preferences.edit().putInt(PREF_IDLE_TIMEOUT_MINUTES, minutes.coerceIn(MIN_IDLE_TIMEOUT_MINUTES, MAX_IDLE_TIMEOUT_MINUTES)).apply()
    }

    fun setSession(sessionId: String) {
        if (session == sessionId) return
        session = sessionId
        try {
            val file = stateFile() ?: return
            if (!file.exists()) return
            val stored = JSONObject(file.readText())
            stored.optJSONObject("tabURLs")?.let { urls ->
                urls.keys().forEach { key -> key.toIntOrNull()?.let { urls.optString(key, null)?.let { url -> savedURLs[it] = url } } }
            }
            selection.value = stored.optInt("selectedTabId", 0)
            val w = stored.optInt("sessionViewportWidth", 0)
            val h = stored.optInt("sessionViewportHeight", 0)
            if (w > 0 && h > 0) { localWidth.value = w; localHeight.value = h }
            if (tabState.value.isNotEmpty()) scope.launch { refreshViewports() }
        } catch (_: Exception) { }
    }

    private fun stateFile(): File? = session?.let { File(File(context.filesDir, "browser_tabs").apply { mkdirs() }, "$it.json") }
    private fun persist() {
        try {
            val file = stateFile() ?: return
            tabState.value.forEach { tab -> tab.manager.currentURL.value.takeIf { it.isNotEmpty() }?.let { savedURLs[tab.id] = it } }
            val urls = JSONObject()
            savedURLs.forEach { (id, url) -> urls.put(id.toString(), url) }
            val value = JSONObject().put("selectedTabId", selection.value).put("tabURLs", urls)
            if (localWidth.value > 0 && localHeight.value > 0) value.put("sessionViewportWidth", localWidth.value).put("sessionViewportHeight", localHeight.value)
            file.parentFile?.mkdirs()
            file.writeText(value.toString())
        } catch (_: Exception) { }
    }

    private fun createTab(): Tab {
        val manager = newManager()
        if (profile.value == UserAgentProfile.CUSTOM && !customAgent.isNullOrEmpty()) manager.setUserAgent(profile.value, customAgent)
        val size = resolvedViewportSize()
        manager.applyViewport(size.first, size.second)
        val tab = Tab(nextId++, manager)
        manager.isAgentDriving = { isAgentDriven(tabState.value.find { it.id == tab.id }?.activity) }
        manager.isHeld = { checkoutHold.isSet }
        manager.onNewWindow = { message -> openPopup(message, tab.id) }
        manager.onCloseWindow = { scope.launch { closeTabFromUI(tab.id) } }
        manager.onDownloadStart = { url, agent, disposition, mime, length -> startUrlDownload(url, agent, disposition, mime, length) }
        manager.onBlobDownloadData = { bytes, name, mime -> saveBlobDownload(bytes, name, mime) }
        tabState.value = tabState.value + tab
        tab.needsInitialBlankPage = true
        savedURLs[tab.id]?.let { manager.loadURL(it); tab.needsInitialBlankPage = false }
        return tab
    }

    private fun openPopup(message: Message, openerId: Int) {
        if (tabState.value.size >= MAX_TABS) return
        val tab = createTab()
        tab.activity.openedFrom(tabState.value.find { it.id == openerId }?.activity)
        tab.needsInitialBlankPage = false
        selection.value = tab.id
        (message.obj as? WebView.WebViewTransport)?.let { it.webView = tab.manager.webView; message.sendToTarget() }
        persist()
    }

    fun ensureTabForUI(): Tab {
        tabState.value.firstOrNull()?.let { return it }
        val tab = createTab()
        selection.value = tab.id
        persist()
        return tab
    }

    suspend fun newTabFromUI(): Tab? = withContext(Dispatchers.Main) {
        if (tabState.value.size >= MAX_TABS) return@withContext null
        val tab = createTab()
        if (tab.needsInitialBlankPage) { tab.manager.loadBlankPage(); tab.needsInitialBlankPage = false }
        selection.value = tab.id
        persist()
        tab
    }

    fun selectTab(id: Int) {
        if (tabState.value.none { it.id == id }) return
        selection.value = id
        persist()
    }

    suspend fun closeTabFromUI(tabId: Int) = withContext(Dispatchers.Main) {
        tabState.value.find { it.id == tabId }?.inUseGraceJob?.cancel()
        tabState.value = tabState.value.filterNot { it.id == tabId }
        savedURLs.remove(tabId)
        if (selection.value == tabId) selection.value = tabState.value.firstOrNull()?.id ?: 0
        persist()
    }

    suspend fun resetTabsFromUI() = withContext(Dispatchers.Main) {
        tabState.value.forEach { it.inUseGraceJob?.cancel(); savedURLs.remove(it.id) }
        tabState.value = emptyList()
        ensureTabForUI()
        Unit
    }

    fun selectOrCreateTabForURL(url: String): Tab? {
        fun key(value: String): Pair<String?, String?>? = try {
            val parsed = android.net.Uri.parse(value)
            parsed.host to parsed.path?.trimEnd('/')
        } catch (_: Exception) { null }
        val wanted = key(url)
        val existing = tabState.value.find { wanted != null && key(it.manager.currentURL.value) == wanted }
        if (existing != null) { selectTab(existing.id); return existing }
        if (tabState.value.size >= MAX_TABS) return null
        val tab = createTab()
        tab.manager.loadURL(url)
        tab.needsInitialBlankPage = false
        selection.value = tab.id
        persist()
        return tab
    }

    /**
     * Fronts a checkout card's page ([checkoutTab]) with the person in control, as the browser's Take Over does, and holds
     * Senko off the pool until their next message ([checkoutHold]). Main thread.
     */
    fun showCheckout(url: String) {
        checkoutHold.set()
        releaseAllTabs()
        // A script Senko ran goes on for as long as its page is open, and reaches a tab that page opened. An address that differs
        // only after the # keeps the page open. So each tab with one is closed, and the card gets a fresh tab.
        val scripted = tabState.value.filter { it.manager.agentScript.isSet }
        scripted.forEach(::drop)
        val open = tabState.value
        open.forEach { it.manager.dropInterceptedDialogs() }
        val choice = if (scripted.isNotEmpty()) CheckoutTabChoice.OpenNew else checkoutTab(
            BrowserInputResolver.host(url).orEmpty(), selection.value.takeIf { id -> open.any { it.id == id } },
            open.map { it.id to it.manager.run { tabAddress(webView.url, lastRequestedURL, currentURL.value) } }, canOpenTab = open.size < MAX_TABS,
        )
        val tab = when (choice) {
            is CheckoutTabChoice.Keep -> open.first { it.id == choice.id }
            is CheckoutTabChoice.Select -> open.first { it.id == choice.id }
            CheckoutTabChoice.OpenNew -> createTab()
            CheckoutTabChoice.LoadInSelected -> open.find { it.id == selection.value } ?: open.first()
        }
        if (choice == CheckoutTabChoice.OpenNew || choice == CheckoutTabChoice.LoadInSelected) {
            tab.manager.loadURL(url)
            tab.needsInitialBlankPage = false
        }
        // Paying starts the idle time afresh, so the tab isn't evicted a moment later.
        tab.lastActivityDate = Date()
        selection.value = tab.id
        persist()
    }

    /** Closes [tab] and ends what runs on its page. The caller selects another tab and saves. */
    private fun drop(tab: Tab) {
        tabState.value = tabState.value.filterNot { it.id == tab.id }
        savedURLs.remove(tab.id)
        tab.manager.leavePage()
    }

    fun setUserAgentFromUI(profile: UserAgentProfile, customUA: String? = null) {
        this.profile.value = profile
        customAgent = customUA
        tabState.value.forEach { it.manager.setUserAgent(profile, customUA) }
        scope.launch { refreshViewports() }
    }

    /**
     * A borrower is done with [ids] (C2): they stop being in use now, without waiting out the grace period. Callable from
     * any thread (a run ends on IO): the write runs on the main thread, like every other structural change to the tabs,
     * so a tab the user opens or closes at the same moment isn't lost.
     */
    fun releaseTabs(ids: Set<Int>) {
        if (ids.isEmpty()) return
        CoroutineScope(Dispatchers.Main.immediate).launch { releaseTabsOnMain(ids) }
    }

    private fun releaseTabsOnMain(ids: Set<Int>) {
        val now = Date()
        tabState.value = tabState.value.map { tab ->
            if (tab.id !in ids) tab else { tab.inUseGraceJob?.cancel(); tab.copy(inUse = false, inUseGraceJob = null, lastActivityDate = now) }
        }
        persist()
    }

    fun releaseAllTabs() {
        tabState.value = tabState.value.map { it.inUseGraceJob?.cancel(); it.copy(inUse = false, inUseGraceJob = null) }
    }

    /** Drops the tabs idle past the user's limit. None while the person pays: the shop's page may wait behind a bank's popup. */
    fun evictIdleTabs() {
        if (checkoutHold.isSet) return
        val cutoff = System.currentTimeMillis() - idleTimeoutMinutes * 60_000L
        val expired = tabState.value.filter { !it.inUse && it.lastActivityDate.time <= cutoff }
        expired.forEach { it.inUseGraceJob?.cancel() }
        tabState.value = tabState.value - expired.toSet()
        persist()
    }

    fun resolvedViewportSize(): Pair<Int, Int> = when {
        localWidth.value > 0 && localHeight.value > 0 -> localWidth.value to localHeight.value
        globalWidth.value > 0 && globalHeight.value > 0 -> globalWidth.value to globalHeight.value
        else -> profile.value.viewportSize
    }
    fun setGlobalViewportFromUI(width: Int, height: Int): Job = scope.launch { viewportLock.withLock { setGlobalViewport(width, height) } }
    suspend fun setGlobalViewport(width: Int, height: Int) {
        globalWidth.value = width.coerceAtLeast(0)
        globalHeight.value = height.coerceAtLeast(0)
        preferences.edit().putInt(PREF_GLOBAL_VIEWPORT_WIDTH, globalWidth.value).putInt(PREF_GLOBAL_VIEWPORT_HEIGHT, globalHeight.value).apply()
        refreshViewports()
    }
    suspend fun setSessionViewport(width: Int, height: Int) {
        localWidth.value = width.coerceAtLeast(0)
        localHeight.value = height.coerceAtLeast(0)
        persist()
        refreshViewports()
    }
    suspend fun resetSessionViewport() = setSessionViewport(0, 0)
    private suspend fun refreshViewports() = withContext(Dispatchers.Main) {
        val (width, height) = resolvedViewportSize()
        tabState.value.forEach { it.manager.applyViewport(width, height); it.manager.reloadAndWait() }
    }

    /**
     * Runs a Senko action, unless the person is paying on a page here ([checkoutHold]): then it answers
     * [CheckoutHold.NOT_RUN], or [CheckoutHold.LEFT_OUT] when it was already running at the tap.
     */
    suspend fun execute(input: BrowserActionInput, singleTab: Boolean = false): BrowserActionResult {
        var ran = false
        return checkoutHold.guard(
            CheckoutHold.REFUSAL,
            leftOut = { if (ran) BrowserActionResult(CheckoutHold.LEFT_OUT, it.success) else CheckoutHold.REFUSAL },
        ) { perform(input, singleTab) { ran = true } }
    }

    /** [onRun] is called once the action itself starts, after every wait and question ahead of it. */
    private suspend fun perform(input: BrowserActionInput, singleTab: Boolean, onRun: () -> Unit): BrowserActionResult {
        // Senko opens web pages only (R15): a javascript: address would run in the page, past the confirmations.
        BrowserActionGuard.schemeRefusal(input)?.let { return it }
        if (input.action in POOL_ACTIONS) onRun()
        when (input.action) {
            BrowserAction.LIST_TABS -> return BrowserActionResult(if (tabs.value.isEmpty()) "No open tabs" else tabs.value.joinToString("\n") {
                "${if (it.id == selection.value) "*" else " "} Tab ${it.id}: ${it.manager.pageTitle.value.ifEmpty { "(blank)" }} — ${it.manager.currentURL.value.ifEmpty { "about:blank" }}"
            })
            BrowserAction.CLOSE_TAB -> {
                val id = input.tabId ?: selection.value
                if (tabs.value.none { it.id == id }) return BrowserActionResult.error("Tab $id not found")
                closeTabFromUI(id)
                return BrowserActionResult("Closed tab $id")
            }
            BrowserAction.NEW_TAB -> return withContext(Dispatchers.Main) {
                if (tabs.value.size >= MAX_TABS) return@withContext BrowserActionResult.error("Maximum $MAX_TABS tabs reached")
                val tab = createTab()
                if (input.url != null) { tab.manager.loadURL(input.url); tab.needsInitialBlankPage = false }
                else if (tab.needsInitialBlankPage) { tab.manager.loadBlankPage(); tab.needsInitialBlankPage = false }
                tab.activity.acted()
                selection.value = tab.id
                persist()
                BrowserActionResult("Opened new tab ${tab.id}${input.url?.let { " at $it" }.orEmpty()}. Use tab_id: ${tab.id} to target this tab.", tabId = tab.id)
            }
            BrowserAction.SET_VIEWPORT -> {
                tabs.value.forEach { it.activity.acted() }
                if (input.reset) {
                    resetSessionViewport()
                    val (w, h) = resolvedViewportSize()
                    return BrowserActionResult("Viewport reset to default (${w}x$h)")
                }
                val w = input.viewportWidth ?: 0
                val h = input.viewportHeight ?: 0
                if (w <= 0 || h <= 0) return BrowserActionResult.error("set_viewport requires positive --width and --height, or --reset to restore defaults")
                setSessionViewport(w, h)
                return BrowserActionResult("Viewport set to ${w}x$h (session override)")
            }
            else -> Unit
        }
        val follow = followedTab(input, singleTab)
        val acquired = follow == null
        val tab = follow ?: acquire() ?: return CheckoutHold.REFUSAL
        var entered = false
        // The target is resolved once: the intent, the card and the action all use this tab, even if the user switches tabs.
        val result = lanes.run(
            tab.id, input, GuardTarget(tab), confirmer,
            // The Browser's own chat asks on a card before every script; any other chat follows the permission row.
            scriptRule = if (followsVisibleTab) null else ::scriptRefusal,
            stop = { CheckoutHold.REFUSAL.takeIf { checkoutHold.isSet } },
            enter = enter@{
                // Waited for the tab while the person tapped "Pay in browser": the page stays theirs, in front and not busy.
                if (checkoutHold.isSet) return@enter
                entered = true
                tab.activity.started()
                tab.inUseGraceJob?.cancel()
                tab.inUseGraceJob = null
                tab.inUse = true
                tab.lastActivityDate = Date()
                withContext(Dispatchers.Main) {
                    if (checkoutHold.isSet) return@withContext
                    if (!acquired) selection.value = tab.id
                    if (tab.needsInitialBlankPage) { tab.manager.loadBlankPage(); tab.needsInitialBlankPage = false }
                }
            },
            exit = exit@{
                if (!entered) return@exit
                tab.activity.ended()
                if (acquired) tab.inUseGraceJob = scope.launch { delay(15_000); tab.inUse = false; tab.lastActivityDate = Date() }
                else tab.inUse = false
            },
        ) {
            // Checked where showCheckout runs, so no action starts on the page after the tap.
            val result = withContext(Dispatchers.Main) {
                if (checkoutHold.isSet) return@withContext null
                onRun()
                tab.manager.execute(input)
            } ?: return@run CheckoutHold.REFUSAL
            tab.lastActivityDate = Date()
            persist()
            val dialogs = tab.manager.drainInterceptedDialogReport().orEmpty()
            result.copy(text = dialogs + result.text + "\n  tab_id: ${tab.id}", tabId = tab.id, pageURL = tab.manager.currentURL.value)
        }
        if (result != null) return result
        if (acquired) tab.inUse = false
        return BrowserActionResult.error(context.getString(R.string.browser_use_tab_busy_timeout, tab.id, (TAB_BUSY_WAIT_MS / 1000).toInt()))
    }

    /**
     * Runs [block] holding tab [id]'s lane, like a Senko [execute] on it: the Ask panel's fill_form, so it can't change
     * a form whose submit waits on a card. During the checkout hold [block] doesn't run. False when the lane stayed busy for
     * [TAB_BUSY_WAIT_MS].
     */
    internal suspend fun inLane(id: Int, block: suspend () -> Unit): Boolean = lanes.hold(id) {
        if (checkoutHold.isSet) return@hold
        val activity = tabState.value.find { it.id == id }?.activity
        activity?.started()
        try { block() } finally { activity?.ended() }
    } != null

    /** Null when the "Website scripts" permission lets a script run in this chat; else its refusal. */
    private suspend fun scriptRefusal(): BrowserActionResult? =
        BrowserActionGuard.scriptRefusal(scriptPermission(session ?: OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID))

    /** [tab] as the confirmation reads it: its page's host and intent now, and whether it is still that open tab. */
    private inner class GuardTarget(private val tab: Tab) : BrowserActionGuard.Target {
        override suspend fun host(): String = withContext(Dispatchers.Main) {
            BrowserActionGuard.pageHost(tab.manager.webView.url ?: tab.manager.currentURL.value)
        }
        override suspend fun ownPage(): Boolean = withContext(Dispatchers.Main) {
            BrowserActionGuard.isOwnPage(tab.manager.webView.url ?: tab.manager.currentURL.value)
        }
        override suspend fun submitIntent(input: BrowserActionInput) = submitIntentReader(tab.manager, input)
        override fun isOpen(): Boolean = !checkoutHold.isSet && tabState.value.any { it.id == tab.id && it.manager === tab.manager }
    }

    /**
     * The open tab an action runs on without acquiring one: the requested tab when open; else the front tab for
     * actions that don't open a page, the shell ([singleTab]) and a pool that [followsVisibleTab] when no tab is named.
     * Null: an agent `navigate` acquires a free or new tab.
     */
    internal fun followedTab(input: BrowserActionInput, singleTab: Boolean): Tab? {
        input.tabId?.let { id -> tabs.value.find { it.id == id } }?.let { return it }
        val front = singleTab || !input.action.opensNewPage || (followsVisibleTab && input.tabId == null)
        return if (front) tabs.value.find { it.id == selection.value } else null
    }

    /** A free or new tab, now in use and in front; null when the checkout hold started while it waited for one. */
    private suspend fun acquire(): Tab? {
        val start = System.currentTimeMillis()
        while (true) {
            val tab = withContext(Dispatchers.Main) {
                val available = allocationLock.withLock {
                    // showCheckout also runs on the main thread, so it can't start before the tab is taken below.
                    if (checkoutHold.isSet) return@withContext null
                    val candidate = tabs.value.firstOrNull { !it.inUse }
                        ?: if (tabs.value.size < MAX_TABS) createTab() else null
                    candidate?.also { it.inUse = true; selection.value = it.id }
                }
                available?.also {
                    if (it.needsInitialBlankPage) { it.needsInitialBlankPage = false; it.manager.loadBlankPage() }
                }
            }
            if (tab != null) return tab
            if (checkoutHold.isSet) return null
            if (System.currentTimeMillis() - start >= 20_000) return withContext(Dispatchers.Main) {
                if (checkoutHold.isSet) null else tabs.value.minBy { it.lastActivityDate.time }.also { it.inUse = true; selection.value = it.id }
            }
            delay(250)
        }
    }

    private val transfers = BrowserTransfers(context, scope, { session })
    val activeDownload: StateFlow<DownloadUiState?> get() = transfers.active
    val downloads: StateFlow<List<DownloadEntry>> get() = transfers.entries
    var onDownloadEvent: ((String) -> Unit)?
        get() = transfers.notice
        set(value) { transfers.notice = value }
    fun cancelDownload(id: Long) = transfers.cancel(id)
    fun markDownloadsSeen() = transfers.markSeen()
    fun clearFinishedDownloads() = transfers.clearFinished()
    internal fun startUrlDownload(url: String, userAgent: String?, contentDisposition: String?, mimeType: String?, contentLength: Long) = transfers.start(url, userAgent, contentDisposition, mimeType, contentLength)
    internal fun saveBlobDownload(data: ByteArray, filename: String, mimeType: String?) = transfers.save(data, filename, mimeType)
}
