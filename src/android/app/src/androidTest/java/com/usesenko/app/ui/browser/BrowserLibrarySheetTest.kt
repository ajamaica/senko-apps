package com.usesenko.app.ui.browser

import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.lifecycleScope
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.Calendar

class BrowserLibrarySheetTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    private val recomposers = mutableListOf<Recomposer>()
    private val pools = mutableListOf<BrowserTabPool>()
    private val events = mutableListOf<String>()
    private var olderDayKey: String? = null
    private lateinit var ownedFiles: File
    private val history get() = BrowserHistoryStore.getInstance(ui.activity.applicationContext)

    @Before fun isolate() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.browserchecks"
        if (arguments.getString("browserSettingsIsolated") == "true") assertTrue("Isolated browser fixture required", isolated)
        else org.junit.Assume.assumeTrue(isolated)
        instrumentation.runOnMainSync { history.clear() }
        ownedFiles = File(ui.activity.cacheDir, "shared/browser-library-" + java.util.UUID.randomUUID()).apply { mkdirs() }
    }
    @After fun dispose() {
        instrumentation.runOnMainSync { recomposers.forEach { it.cancel() }; pools.forEach { it.releaseAllTabs() } }
        if (::ownedFiles.isInitialized) ownedFiles.deleteRecursively()
    }
    private fun observe(name: String, fields: Map<String, Any>) {
        val olderDay = olderDayKey
        val stableFields = fields.mapValues { (key, value) ->
            if (key == "labels" && value is String) value.split('|').map { if (it == olderDay) "OLDER_DAY" else it }.sorted().joinToString("|") else value
        }
        val actual = JSONObject(stableFields)
        android.util.Log.i("SenkoBrowserLibraryCheck", "$name|$actual")
        if (arguments.getString("browserLibraryRecord") == "true") return
        val baseline = instrumentation.context.assets.open("browser-library.json").bufferedReader().use { JSONObject(it.readText()) }
        val corrections = instrumentation.context.assets.open("browser-library-corrections.json").bufferedReader().use { JSONObject(it.readText()) }
        val expected = corrections.optJSONObject(name) ?: baseline.getJSONObject(name)
        assertEquals(name, expected.toString(), actual.toString())
    }
    private fun label(id: Int) = instrumentation.targetContext.getString(id)
    private fun labels(): String = ui.onAllNodes(isRoot(), true).fetchSemanticsNodes().flatMap { root ->
        fun flatten(node: androidx.compose.ui.semantics.SemanticsNode): List<androidx.compose.ui.semantics.SemanticsNode> = listOf(node) + node.children.flatMap(::flatten)
        flatten(root)
    }.flatMap { node -> node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } + node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() }.distinct().sorted().joinToString("|")
    private fun capture(name: String) {
        Thread.sleep(400)
        nativeStyles(name)
        if (arguments.getString("browserLibraryCapture") != "true") return
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        bitmap.recycle()
        val prefix = arguments.getString("browserLibraryCapturePrefix").orEmpty()
        val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
        chunks.forEachIndexed { index, data -> android.util.Log.i("SenkoWebPreviewPNG", "$prefix$name|$index|$data"); Thread.sleep(3) }
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "$prefix$name|END|${chunks.size}|$hash")
    }
    private fun nativeStyles(state: String) {
        instrumentation.runOnMainSync {
            val owners = mutableListOf<androidx.compose.ui.semantics.SemanticsOwner>()
            fun find(view: android.view.View) {
                if (view.javaClass.simpleName == "AndroidComposeView") {
                    val getter = view.javaClass.getMethod("getSemanticsOwner").apply { isAccessible = true }
                    owners.add(getter.invoke(view) as androidx.compose.ui.semantics.SemanticsOwner)
                }
                if (view is android.view.ViewGroup) (0 until view.childCount).forEach { find(view.getChildAt(it)) }
            }
            android.view.inspector.WindowInspector.getGlobalWindowViews().forEach(::find)
            val density = instrumentation.targetContext.resources.displayMetrics.density
            fun emit(node: androidx.compose.ui.semantics.SemanticsNode) {
                val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                node.config.getOrNull(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts)
                layouts.firstOrNull()?.let { layout ->
                    val style = layout.layoutInput.style
                    android.util.Log.i("SenkoBrowserLibraryTree", JSONObject(mapOf(
                        "state" to state, "text" to node.config.getOrNull(SemanticsProperties.Text).orEmpty().joinToString("|") { it.text },
                        "left" to node.boundsInRoot.left / density, "top" to node.boundsInRoot.top / density,
                        "width" to node.boundsInRoot.width / density, "height" to node.boundsInRoot.height / density,
                        "font" to style.fontSize.value, "weight" to (style.fontWeight?.weight ?: 400),
                        "line" to style.lineHeight.toString(), "spacing" to style.letterSpacing.toString(),
                        "color" to style.color.toString(), "family" to style.fontFamily.toString()
                    )).toString())
                }
                node.children.forEach(::emit)
            }
            owners.forEach { emit(it.unmergedRootSemanticsNode) }
        }
    }

    private fun mount(downloads: BrowserTabPool? = null) {
        val shown = mutableStateOf(true)
        ui.activityRule.scenario.onActivity { activity ->
            val context = AndroidUiDispatcher.CurrentThread
            val recomposer = Recomposer(context).also(recomposers::add)
            activity.lifecycleScope.launch(context) { recomposer.runRecomposeAndApplyChanges() }
            activity.setContent(parent = recomposer) {
                SenkoTheme(darkTheme = arguments.getString("browserLibraryDark") == "true") {
                    if (shown.value) {
                        val dismiss = { events.add("dismiss"); shown.value = false; Unit }
                        if (downloads == null) BrowserHistorySheet(history, { events.add("navigate:" + it) }, dismiss)
                        else BrowserDownloadsSheet(downloads, dismiss)
                    }
                }
            }
        }
        if (downloads == null) ui.waitForIdle()
        else awaitNative { accessibilityLabels().contains(label(R.string.browser_downloads_title)) }
    }
    private fun awaitNative(condition: () -> Boolean) {
        val deadline = android.os.SystemClock.uptimeMillis() + 5_000
        while (!condition() && android.os.SystemClock.uptimeMillis() < deadline) Thread.sleep(30)
        assertTrue("Native condition did not settle", condition())
    }
    private fun accessibilityNodes(): List<android.view.accessibility.AccessibilityNodeInfo> {
        fun collect(node: android.view.accessibility.AccessibilityNodeInfo): List<android.view.accessibility.AccessibilityNodeInfo> =
            listOf(node) + (0 until node.childCount).flatMap { index -> node.getChild(index)?.let(::collect).orEmpty() }
        return instrumentation.uiAutomation.rootInActiveWindow?.let(::collect).orEmpty()
    }
    private fun accessibilityLabels(): String = accessibilityNodes().flatMap { node ->
        listOfNotNull(node.text?.toString(), node.contentDescription?.toString()).flatMap { it.split('\n') }
    }.distinct().sorted().joinToString("|")
    private fun accessibleClick(text: String) {
        var node: android.view.accessibility.AccessibilityNodeInfo? = accessibilityNodes().single { it.text?.toString() == text || it.contentDescription?.toString() == text }
        while (node != null && !node.isClickable) node = node.parent
        assertNotNull("Clickable accessibility ancestor for $text", node)
        assertTrue(node!!.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK))
    }
    private fun seedHistory() {
        fun timestamp(days: Int, hour: Int, minute: Int) = Calendar.getInstance().apply {
            add(Calendar.DAY_OF_YEAR, days); set(Calendar.HOUR_OF_DAY, hour); set(Calendar.MINUTE, minute)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val fixtures = listOf(
            BrowserHistoryStore.Entry("alpha", "https://alpha.library.invalid/one", "Fixture Alpha", timestamp(0, 11, 23)),
            BrowserHistoryStore.Entry("beta", "https://beta.library.invalid/two", "Fixture Beta", timestamp(-1, 12, 34)),
            BrowserHistoryStore.Entry("untitled", "https://gamma.library.invalid/three", "", timestamp(-3, 13, 45)),
        )
        instrumentation.runOnMainSync {
            val field = BrowserHistoryStore::class.java.getDeclaredField("entries").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST") val entries = field.get(history) as MutableList<BrowserHistoryStore.Entry>
            entries.clear(); entries.addAll(fixtures)
            olderDayKey = history.groupedByDay().keys.single { it != "Today" && it != "Yesterday" }
            android.util.Log.i("SenkoBrowserLibraryTree", JSONObject(mapOf("groupKeys" to history.groupedByDay().keys.joinToString("|"))).toString())
        }
    }
    @Test fun emptyHistoryAndDone() {
        mount()
        observe("history-empty", mapOf("labels" to labels()))
        capture("history-empty")
        ui.onNodeWithText(label(R.string.browser_history_done)).performClick()
        observe("history-done", mapOf("events" to events.joinToString("|")))
    }
    @Test fun historyGroupsSearchAndNavigation() {
        seedHistory()
        mount()
        observe("history-grouped", mapOf("labels" to labels()))
        capture("history-grouped")
        val search = ui.onNode(hasSetTextAction())
        search.performTextReplacement("invalid/one")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        observe("history-search-url", mapOf("labels" to labels()))
        search.performTextReplacement("   ")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        observe("history-search-blank", mapOf("labels" to labels()))
        search.performTextReplacement("BeTA")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        observe("history-search", mapOf("labels" to labels()))
        capture("history-search")
        search.performTextReplacement("no such fixture")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        observe("history-no-match", mapOf("labels" to labels()))
        search.performTextReplacement("Alpha")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        ui.onNode(hasText("Fixture Alpha") and hasClickAction()).performClick()
        observe("history-navigation", mapOf("events" to events.joinToString("|")))
    }
    @Test fun clearingHistoryRequiresConfirmation() {
        seedHistory()
        mount()
        ui.onNode(hasText(label(R.string.browser_history_clear)) and hasClickAction()).performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithText(label(R.string.browser_history_clear_dialog_title)).fetchSemanticsNodes().isNotEmpty() }
        observe("history-confirmation", mapOf("labels" to labels()))
        capture("history-confirmation")
        ui.onNodeWithText(label(R.string.cancel)).performClick()
        observe("history-cancel-clear", mapOf("remaining" to history.getEntries().size))
        ui.onNode(hasText(label(R.string.browser_history_clear)) and hasClickAction()).performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithText(label(R.string.browser_history_clear_dialog_title)).fetchSemanticsNodes().isNotEmpty() }
        ui.onNode(hasText(label(R.string.browser_history_clear)) and hasClickAction() and hasAnyAncestor(isDialog() and hasAnyDescendant(hasText(label(R.string.browser_history_clear_dialog_title))))).performClick()
        ui.waitUntil(5_000) { history.getEntries().isEmpty() }
        observe("history-cleared", mapOf("labels" to labels(), "remaining" to history.getEntries().size))
    }
    private fun pool(): BrowserTabPool {
        lateinit var pool: BrowserTabPool
        instrumentation.runOnMainSync { pool = BrowserTabPool(ui.activity.applicationContext).also(pools::add) }
        return pool
    }
    private fun seedDownloads(pool: BrowserTabPool) {
        val file = File(ownedFiles, "completed.txt").apply { writeText("Fixture download") }
        val entries = listOf(
            BrowserTabPool.DownloadEntry(101, "known.bin", null, 256, 1024, BrowserTabPool.DownloadState.DOWNLOADING, startedAt = 1000),
            BrowserTabPool.DownloadEntry(102, "unknown.bin", null, 4096, -1, BrowserTabPool.DownloadState.DOWNLOADING, startedAt = 2000),
            BrowserTabPool.DownloadEntry(103, "completed.txt", file, 1048576, 1048576, BrowserTabPool.DownloadState.COMPLETED, startedAt = 3000),
            BrowserTabPool.DownloadEntry(104, "failed.bin", null, 0, 512, BrowserTabPool.DownloadState.FAILED, "Fixture network failure", 4000),
        )
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_downloads").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST") val state = field.get(pool) as MutableStateFlow<List<BrowserTabPool.DownloadEntry>>
            state.value = entries
        }
    }
    @Test fun markingSeenCannotRestoreStaleDownloadState() {
        val pool = pool()
        val active = BrowserTabPool.DownloadEntry(501, "racing.bin", null, 1, 42, BrowserTabPool.DownloadState.DOWNLOADING, startedAt = 0)
        val finished = BrowserTabPool.DownloadEntry(502, "already.txt", null, 42, 42, BrowserTabPool.DownloadState.COMPLETED, startedAt = 0)
        val backing = MutableStateFlow(listOf(active, finished))
        val interleaved = java.util.concurrent.atomic.AtomicBoolean(false)
        val racing = object : MutableStateFlow<List<BrowserTabPool.DownloadEntry>> by backing {
            override var value: List<BrowserTabPool.DownloadEntry>
                get() {
                    val snapshot = backing.value
                    if (interleaved.compareAndSet(false, true)) {
                        // A worker publishes completion between the UI read and write.
                        backing.value = snapshot.map { if (it.id == 501L) it.copy(state = BrowserTabPool.DownloadState.COMPLETED) else it }
                    }
                    return snapshot
                }
                set(value) { backing.value = value }
        }
        instrumentation.runOnMainSync {
            BrowserTabPool::class.java.getDeclaredField("_downloads").apply { isAccessible = true }.set(pool, racing)
            pool.markDownloadsSeen()
        }
        observe("downloads-mark-seen-race", mapOf("interleaved" to interleaved.get(),
            "states" to backing.value.joinToString("|") { "${it.id}:${it.state}:${it.seen}" }))
    }

    @Test fun lateTerminalStatesStayUnseenUntilNextOpen() {
        val pool = pool()
        seedDownloads(pool)
        mount(pool)
        awaitNative { pool.downloads.value.filter { it.id >= 103 }.all { it.seen } }
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_downloads").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST") val state = field.get(pool) as MutableStateFlow<List<BrowserTabPool.DownloadEntry>>
            state.value = state.value.map { entry ->
                when (entry.id) {
                    101L -> entry.copy(state = BrowserTabPool.DownloadState.COMPLETED)
                    102L -> entry.copy(state = BrowserTabPool.DownloadState.FAILED)
                    else -> entry
                }
            }
        }
        awaitNative { accessibilityLabels().split('|').none { it == label(R.string.browser_downloads_cancel) } }
        Thread.sleep(400)
        observe("downloads-late-terminal", mapOf("states" to pool.downloads.value.joinToString("|") { "${it.id}:${it.state}:${it.seen}" }))
    }
    @Test fun longDownloadNamesKeepTheirSuffix() {
        val pool = pool()
        val filename = "Quarterly-report-" + "a".repeat(80) + ".tar.gz"
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_downloads").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST") val state = field.get(pool) as MutableStateFlow<List<BrowserTabPool.DownloadEntry>>
            state.value = listOf(BrowserTabPool.DownloadEntry(401, filename, null, 42, 42, BrowserTabPool.DownloadState.COMPLETED, startedAt = 0))
        }
        mount(pool)
        observe("downloads-long-name", mapOf("labels" to accessibilityLabels()))
    }

    @Test fun downloadedFileIntentContract() {
        val facade = sequenceOf("BrowserDownloadsSheetKt", "BrowserLibrarySheetsKt")
            .mapNotNull { runCatching { Class.forName("com.usesenko.app.ui.browser.$it") }.getOrNull() }.first()
        val open = facade.getDeclaredMethod("openDownloadedFile", android.content.Context::class.java, BrowserTabPool.DownloadEntry::class.java).apply { isAccessible = true }
        val intents = mutableListOf<android.content.Intent>()
        val context = object : android.content.ContextWrapper(instrumentation.targetContext) {
            override fun startActivity(intent: android.content.Intent) { intents.add(intent) }
        }
        for ((name, file) in listOf("text" to File(ownedFiles, "fixture.txt").apply { writeText("Fixture") },
            "image" to File(ownedFiles, "fixture.jpg").apply { writeBytes(byteArrayOf(1, 2, 3)) },
            "unknown" to File(ownedFiles, "fixture.senko_fixture").apply { writeText("Fixture") },
            "missing" to File(ownedFiles, "missing.txt"), "null" to null)) {
            intents.clear()
            val entry = BrowserTabPool.DownloadEntry(201, file?.name ?: "none.txt", file, 7, 7, BrowserTabPool.DownloadState.COMPLETED, startedAt = 0)
            instrumentation.runOnMainSync { open.invoke(null, context, entry) }
            val outer = intents.singleOrNull()
            @Suppress("DEPRECATION") val nested = outer?.getParcelableExtra<android.content.Intent>(android.content.Intent.EXTRA_INTENT)
            val target = nested ?: outer
            observe("open-" + name, mapOf("count" to intents.size, "outerAction" to (outer?.action ?: "none"),
                "outerFlags" to (outer?.flags ?: 0), "action" to (target?.action ?: "none"), "flags" to (target?.flags ?: 0),
                "mime" to (target?.type ?: "none"), "scheme" to (target?.data?.scheme ?: "none"),
                "authority" to (target?.data?.authority ?: "none"), "filename" to (target?.data?.lastPathSegment ?: "none")))
        }
        val failing = object : android.content.ContextWrapper(instrumentation.targetContext) {
            override fun startActivity(intent: android.content.Intent) { throw android.content.ActivityNotFoundException("Fixture: no handler") }
        }
        val entry = BrowserTabPool.DownloadEntry(202, "fixture.txt", File(ownedFiles, "fixture.txt"), 7, 7, BrowserTabPool.DownloadState.COMPLETED, startedAt = 0)
        var threw = false
        instrumentation.runOnMainSync { threw = runCatching { open.invoke(null, failing, entry) }.isFailure }
        observe("open-no-handler", mapOf("threw" to threw))
    }

    @Test fun downloadFailureFallback() {
        val pool = pool()
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_downloads").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST") val state = field.get(pool) as MutableStateFlow<List<BrowserTabPool.DownloadEntry>>
            state.value = listOf(BrowserTabPool.DownloadEntry(301, "failed-without-reason.txt", null, 0, -1, BrowserTabPool.DownloadState.FAILED, startedAt = 0))
        }
        mount(pool)
        observe("downloads-failure-fallback", mapOf("labels" to accessibilityLabels()))
        capture("downloads-failure-fallback")
    }

    @Test fun cancelNativeStreamingDownloadFromPanel() {
        val pool = pool()
        val filename = "senko-library-" + java.util.UUID.randomUUID() + ".bin"
        val server = java.net.ServerSocket(0, 1, java.net.InetAddress.getByName("127.0.0.1"))
        val running = java.util.concurrent.atomic.AtomicBoolean(true)
        val connection = java.util.concurrent.atomic.AtomicReference<java.net.Socket?>()
        val worker = kotlin.concurrent.thread(isDaemon = true, name = "BrowserLibraryFixtureServer") {
            runCatching {
                server.accept().use { socket ->
                    connection.set(socket)
                    val input = socket.getInputStream().bufferedReader()
                    while (!input.readLine().isNullOrEmpty()) { }
                    val output = socket.getOutputStream()
                    output.write("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: 67108864\r\nConnection: close\r\n\r\n".toByteArray())
                    val chunk = ByteArray(4096) { 42 }
                    while (running.get()) { output.write(chunk); output.flush(); Thread.sleep(30) }
                }
            }
        }
        try {
            instrumentation.runOnMainSync {
                pool.setSession(java.util.UUID.randomUUID().toString())
                pool.startUrlDownload("http://127.0.0.1:${server.localPort}/$filename", null,
                    "attachment; filename=\"$filename\"", "application/octet-stream", 67108864)
            }
            awaitNative { pool.downloads.value.isNotEmpty() }
            awaitNative { pool.downloads.value.first().bytesDone > 0 || pool.downloads.value.first().state != BrowserTabPool.DownloadState.DOWNLOADING }
            val active = pool.downloads.value.first()
            assertEquals("Fixture download must stream before cancellation: ${active.failureReason}", BrowserTabPool.DownloadState.DOWNLOADING, active.state)
            mount(pool)
            accessibleClick(label(R.string.browser_downloads_cancel))
            awaitNative { pool.downloads.value.none { it.state == BrowserTabPool.DownloadState.DOWNLOADING } }
            val result = pool.downloads.value.firstOrNull()
            observe("downloads-live-cancel", mapOf("before" to active.state.name, "after" to (result?.state?.name ?: "missing"),
                "reason" to (result?.failureReason ?: "none"), "remaining" to pool.downloads.value.size))
        } finally {
            running.set(false)
            connection.get()?.close()
            server.close()
            worker.join(2_000)
            instrumentation.runOnMainSync { pool.downloads.value.filter { it.state == BrowserTabPool.DownloadState.DOWNLOADING }.forEach { pool.cancelDownload(it.id) } }
            pool.downloads.value.mapNotNull { it.destination }.filter { it.name == filename }.forEach { it.delete() }
        }
    }

    @Test fun emptyDownloads() {
        mount(pool())
        observe("downloads-empty", mapOf("labels" to accessibilityLabels()))
        capture("downloads-empty")
    }
    @Test fun downloadStatesAndClearFinished() {
        val pool = pool()
        seedDownloads(pool)
        mount(pool)
        awaitNative { pool.downloads.value.filter { it.state != BrowserTabPool.DownloadState.DOWNLOADING }.all { it.seen } }
        observe("downloads-states", mapOf("labels" to accessibilityLabels(),
            "seen" to pool.downloads.value.joinToString("|") { "${it.id}:${it.seen}" }))
        capture("downloads-states")
        val monitor = instrumentation.addMonitor(android.content.IntentFilter(android.content.Intent.ACTION_CHOOSER),
            android.app.Instrumentation.ActivityResult(android.app.Activity.RESULT_CANCELED, null), true)
        try {
            accessibleClick(label(R.string.browser_downloads_open))
            awaitNative { monitor.hits == 1 }
            observe("downloads-open-action", mapOf("chooserCount" to monitor.hits))
        } finally { instrumentation.removeMonitor(monitor) }
        accessibleClick(label(R.string.browser_downloads_clear))
        awaitNative { pool.downloads.value.none { it.state != BrowserTabPool.DownloadState.DOWNLOADING } }
        awaitNative { !accessibilityLabels().contains("completed.txt") }
        observe("downloads-clear-finished", mapOf("labels" to accessibilityLabels(), "remaining" to pool.downloads.value.joinToString("|") { it.id.toString() }))
    }
}
