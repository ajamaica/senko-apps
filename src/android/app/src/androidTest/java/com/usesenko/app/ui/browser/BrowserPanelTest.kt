package com.usesenko.app.ui.browser

import android.content.res.Configuration
import android.os.LocaleList
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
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
import kotlinx.coroutines.launch
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** Native panel characterization with the real pool and an intercepted suggestion transport. */
class BrowserPanelTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    private lateinit var pool: BrowserTabPool
    private val recomposers = mutableListOf<Recomposer>()
    private val events = java.util.concurrent.CopyOnWriteArrayList<String>()
    private val launches = java.util.concurrent.CopyOnWriteArrayList<android.content.Intent>()
    private lateinit var pages: OwnedPages
    private var priorSuggestions: Any? = null
    private var suggestionsField: java.lang.reflect.Field? = null
    private val english by lazy {
        instrumentation.targetContext.createConfigurationContext(Configuration(instrumentation.targetContext.resources.configuration).apply {
            setLocales(LocaleList.forLanguageTags("en-US"))
        })
    }
    private val dispatchContext by lazy {
        object : android.content.ContextWrapper(english) {
            override fun startActivity(intent: android.content.Intent) { launches.add(android.content.Intent(intent)) }
            override fun startActivity(intent: android.content.Intent, options: android.os.Bundle?) { launches.add(android.content.Intent(intent)) }
        }
    }
    @Before fun isolate() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.browserchecks"
        if (arguments.getString("browserSettingsIsolated") == "true") assertTrue("Isolated browser fixture required", isolated)
        else org.junit.Assume.assumeTrue(isolated)
        // Ask Senko shows only with the app's chat store up (BrowserSheet's browserAskAvailable); the goldens expect it.
        assertNotNull("SenkoApp's chat store is up in the test process",
            (instrumentation.targetContext.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull)
        instrumentation.runOnMainSync {
            BrowserHistoryStore.getInstance(english).clear()
            pool = BrowserTabPool(english).apply { setSession(java.util.UUID.randomUUID().toString()) }
        }
        pages = OwnedPages()
        val client = okhttp3.OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            check(request.url.host == "suggestqueries.google.com")
            val query = request.url.queryParameter("q").orEmpty()
            val body = org.json.JSONArray().put(query).put(org.json.JSONArray().put("Fixture suggestion")).toString()
            okhttp3.Response.Builder().request(request).protocol(okhttp3.Protocol.HTTP_1_1).code(200).message("Fixture")
                .body(body.toResponseBody("application/json".toMediaType())).build()
        }.build()
        suggestionsField = BrowserSuggestions::class.java.getDeclaredField("client\$delegate").apply { isAccessible = true }
        priorSuggestions = suggestionsField!!.get(null)
        suggestionsField!!.set(null, lazy { client })
    }
    @After fun dispose() {
        instrumentation.runOnMainSync {
            recomposers.forEach { it.cancel() }
            if (::pool.isInitialized) pool.releaseAllTabs()
        }
        suggestionsField?.set(null, priorSuggestions)
        if (::pages.isInitialized) pages.close()
    }
    /** [callbacks]: the Home browser's Ask Senko (the Browser chat's panel); [chatsEnabled]: the menu's Chats. */
    private fun mount(callbacks: Boolean = true, awaitIdle: Boolean = true, chatsEnabled: Boolean = callbacks) {
        val shown = mutableStateOf(true)
        ui.activityRule.scenario.onActivity { activity ->
            val dispatcher = AndroidUiDispatcher.CurrentThread
            val recomposer = Recomposer(dispatcher).also(recomposers::add)
            activity.lifecycleScope.launch(dispatcher) { recomposer.runRecomposeAndApplyChanges() }
            activity.setContent(parent = recomposer) {
                CompositionLocalProvider(LocalContext provides dispatchContext, LocalConfiguration provides english.resources.configuration) {
                    SenkoTheme(darkTheme = arguments.getString("browserPanelDark") == "true") {
                        if (shown.value) BrowserSheet(pool,
                            onDismiss = { events.add("dismiss"); shown.value = false },
                            askTarget = if (callbacks) com.usesenko.app.browser.ask.BrowserAskModel.Target.Home else null,
                            onShowChats = if (chatsEnabled) ({ events.add("chats") }) else null)
                    }
                }
            }
        }
        if (awaitIdle) ui.waitForIdle()
    }
    private fun nodes(): List<androidx.compose.ui.semantics.SemanticsNode> {
        fun flatten(node: androidx.compose.ui.semantics.SemanticsNode): List<androidx.compose.ui.semantics.SemanticsNode> =
            listOf(node) + node.children.flatMap(::flatten)
        return ui.onAllNodes(isRoot(), true).fetchSemanticsNodes().flatMap(::flatten)
    }
    private fun nativeNodes(): List<androidx.compose.ui.semantics.SemanticsNode> {
        val result = mutableListOf<androidx.compose.ui.semantics.SemanticsNode>()
        instrumentation.runOnMainSync {
            fun flatten(node: androidx.compose.ui.semantics.SemanticsNode) {
                result.add(node)
                node.children.forEach(::flatten)
            }
            fun visit(view: android.view.View) {
                if (view.javaClass.simpleName == "AndroidComposeView") {
                    val owner = view.javaClass.getMethod("getSemanticsOwner").apply { isAccessible = true }.invoke(view) as androidx.compose.ui.semantics.SemanticsOwner
                    flatten(owner.unmergedRootSemanticsNode)
                }
                if (view is android.view.ViewGroup) (0 until view.childCount).forEach { visit(view.getChildAt(it)) }
            }
            android.view.inspector.WindowInspector.getGlobalWindowViews().forEach(::visit)
        }
        return result
    }
    private fun tapScreen(x: Float, y: Float) {
        val time = android.os.SystemClock.uptimeMillis()
        for ((action, offset) in listOf(android.view.MotionEvent.ACTION_DOWN to 0L, android.view.MotionEvent.ACTION_UP to 50L)) {
            val event = android.view.MotionEvent.obtain(time, time + offset, action, x, y, 0)
            try { instrumentation.sendPointerSync(event) } finally { event.recycle() }
        }
    }
    private fun nativeClickText(text: String) {
        val node = nativeNodes().first { n -> n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == text } }
        var point = androidx.compose.ui.geometry.Offset.Zero
        instrumentation.runOnMainSync { point = node.boundsInWindow.center }
        tapScreen(point.x, point.y)
    }
    private fun observe(name: String, extra: Map<String, Any> = emptyMap(), fromNative: Boolean = false) {
        val nodes = if (fromNative) nativeNodes() else nodes()
        val labels = nodes.flatMap { node ->
            node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } + node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()
        }.distinct().sorted().joinToString("|")
        val inputs = nodes.mapNotNull { it.config.getOrNull(SemanticsProperties.EditableText)?.text }.joinToString("|")
        fun descendants(node: androidx.compose.ui.semantics.SemanticsNode): List<androidx.compose.ui.semantics.SemanticsNode> = listOf(node) + node.children.flatMap(::descendants)
        val disabled = nodes.filter { it.config.contains(SemanticsProperties.Disabled) }.flatMap(::descendants).flatMap {
            it.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + it.config.getOrNull(SemanticsProperties.Text).orEmpty().map { text -> text.text }
        }.distinct().sorted().joinToString("|")
        val values = mapOf("labels" to labels, "inputs" to inputs, "disabled" to disabled,
            "tabs" to pool.tabs.value.size, "selectedIndex" to pool.tabs.value.indexOfFirst { it.id == pool.selectedTabId.value },
            "events" to events.joinToString("|")) + extra
        val actual = JSONObject(values.mapValues { (_, value) ->
            if (value is String) value.replace(":${pages.port}", ":PORT") else value
        })
        checkObservation(name, actual)
    }
    private fun checkObservation(name: String, actual: JSONObject) {
        android.util.Log.i("SenkoBrowserPanelCheck", "$name|$actual")
        if (arguments.getString("browserPanelRecord") == "true") return
        val expected = instrumentation.context.assets.open("browser-panel.json").bufferedReader().use { JSONObject(it.readText()).getJSONObject(name) }
        val correction = instrumentation.context.assets.open("browser-panel-corrections.json").bufferedReader().use { JSONObject(it.readText()).optJSONObject(name) }
        correction?.keys()?.forEach { key ->
            check(expected.has(key)) { "Correction must name an original field: $name/$key" }
            expected.put(key, correction.get(key))
        }
        assertEquals(name, expected.toString(), actual.toString())
    }
    private fun capture(name: String) {
        Thread.sleep(400)
        nativeStyles(name)
        if (arguments.getString("browserPanelCapture") != "true") return
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG,100,it) }.toByteArray()
        bitmap.recycle()
        val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
        chunks.forEachIndexed { index, data -> android.util.Log.i("SenkoWebPreviewPNG", "panel-$name|$index|$data");Thread.sleep(3) }
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "panel-$name|END|${chunks.size}|$hash")
    }
    private fun nativeStyles(state: String) {
        instrumentation.runOnMainSync {
            val owners = mutableListOf<androidx.compose.ui.semantics.SemanticsOwner>()
            fun find(view: android.view.View) {
                if (view is android.webkit.WebView && view.isShown) {
                    val position = IntArray(2); view.getLocationOnScreen(position)
                    val scale = view.resources.displayMetrics.density
                    android.util.Log.i("SenkoBrowserPanelTree", JSONObject(mapOf(
                        "state" to state, "kind" to "webview", "left" to position[0] / scale,
                        "top" to position[1] / scale, "width" to view.width / scale, "height" to view.height / scale
                    )).toString())
                }
                if (view.javaClass.simpleName == "AndroidComposeView") {
                    val getter = view.javaClass.getMethod("getSemanticsOwner").apply { isAccessible = true }
                    owners.add(getter.invoke(view) as androidx.compose.ui.semantics.SemanticsOwner)
                }
                if (view is android.view.ViewGroup) (0 until view.childCount).forEach { find(view.getChildAt(it)) }
            }
            android.view.inspector.WindowInspector.getGlobalWindowViews().forEach { view ->
                find(view)
                val attrs = view.layoutParams as? android.view.WindowManager.LayoutParams
                if (attrs != null && view.isShown) android.util.Log.i("SenkoBrowserPanelTree", JSONObject(mapOf(
                    "state" to state, "kind" to "window", "width" to view.width, "height" to view.height,
                    "flags" to attrs.flags, "type" to attrs.type, "softInputMode" to attrs.softInputMode,
                    "barsAppearance" to (view.windowInsetsController?.systemBarsAppearance ?: -1)
                )).toString())
            }
            val density = instrumentation.targetContext.resources.displayMetrics.density
            fun emit(node: androidx.compose.ui.semantics.SemanticsNode) {
                val description = node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty().joinToString("|")
                val tag = node.config.getOrNull(SemanticsProperties.TestTag)
                if (description.isNotEmpty() || tag != null) {
                    android.util.Log.i("SenkoBrowserPanelTree", JSONObject(mapOf(
                        "state" to state, "kind" to "control", "description" to description, "tag" to (tag ?: ""),
                        "left" to node.boundsInRoot.left / density, "top" to node.boundsInRoot.top / density,
                        "width" to node.boundsInRoot.width / density, "height" to node.boundsInRoot.height / density
                    )).toString())
                }
                val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                node.config.getOrNull(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts)
                layouts.firstOrNull()?.let { layout ->
                    val style = layout.layoutInput.style
                    android.util.Log.i("SenkoBrowserPanelTree", JSONObject(mapOf(
                        "state" to state, "text" to node.config.getOrNull(SemanticsProperties.Text).orEmpty().joinToString("|") { it.text },
                        "left" to node.boundsInRoot.left / density, "top" to node.boundsInRoot.top / density,
                        "width" to node.boundsInRoot.width / density, "height" to node.boundsInRoot.height / density,
                        "font" to style.fontSize.value, "weight" to (style.fontWeight?.weight ?: 400),
                        "line" to style.lineHeight.toString(), "spacing" to style.letterSpacing.toString(),
                        "color" to style.color.toString(), "family" to style.fontFamily.toString().replace(Regex("resId=(\\d+)")) { match ->
                            "resId=" + instrumentation.targetContext.resources.getResourceName(match.groupValues[1].toInt())
                        }
                    )).toString())
                }
                node.children.forEach(::emit)
            }
            owners.forEach { emit(it.unmergedRootSemanticsNode) }
        }
    }

    private fun menuAction(resource: Int) {
        ui.onNodeWithTag("browser.menu").performClick()
        ui.onNodeWithText(english.getString(resource)).performClick()
        ui.waitForIdle()
    }
    private fun loadPage() {
        mount()
        ui.onNodeWithTag("browser.address").performClick()
        ui.onNode(hasSetTextAction()).performTextReplacement("http://127.0.0.1:${pages.port}/first")
        ui.onNode(hasSetTextAction()).performImeAction()
        ui.waitUntil(10_000) {
            var ready = false
            instrumentation.runOnMainSync { ready = pool.tabs.value.firstOrNull { it.id == pool.selectedTabId.value }?.manager?.webView?.title == "Fixture Browser Page" }
            ready
        }
        ui.waitForIdle()
    }
    private fun webZoom(): Int {
        var result = -1
        instrumentation.runOnMainSync { result = pool.tabs.value.first { it.id == pool.selectedTabId.value }.manager.webView.settings.textZoom }
        return result
    }
    private fun panelShown(): Boolean = ui.onAllNodesWithTag("browser.ask.panel", true).fetchSemanticsNodes().isNotEmpty()

    /** "Chats" moved from the Ask menu into the ≡ menu (spec 2026-11-25 §4.5). */
    @Test fun chatsCallback() {
        mount()
        ui.onNodeWithTag("browser.menu").performClick()
        ui.onNodeWithTag("browser.menu.chats").performClick()
        ui.waitUntil(5_000) { events.contains("chats") && ui.onAllNodesWithTag("browser.menu.chats").fetchSemanticsNodes().isEmpty() }
        observe("chats")
    }
    @Test fun loadedPageAndAsk() {
        loadPage()
        observe("loaded")
        capture("loaded")
        // Ask opens the panel over the page; the browser stays (no hand-off, no Ask menu).
        ui.onNodeWithTag("browser.askSenko").performClick()
        ui.waitUntil(10_000) { panelShown() }
        ui.onNodeWithTag("browser.address").assertExists()
        assertTrue(events.none { it == "dismiss" })
    }
    @Test fun loadedPageAskOpensPanel() {
        loadPage()
        ui.onNodeWithTag("browser.askSenko").performClick()
        ui.waitUntil(10_000) { panelShown() }
        // Minimize, not close: the panel hides and Ask brings it back.
        ui.onNodeWithTag("browser.ask.minimize", true).performClick()
        ui.waitUntil(5_000) { !panelShown() }
        ui.onNodeWithTag("browser.address").assertExists()
        ui.onNodeWithTag("browser.askSenko").performClick()
        ui.waitUntil(10_000) { panelShown() }
    }
    @Test fun loadedMenuAndShare() {
        loadPage()
        ui.onNodeWithTag("browser.menu").performClick()
        observe("loaded-menu")
        capture("loaded-menu")
        val monitor = instrumentation.addMonitor(android.content.IntentFilter(android.content.Intent.ACTION_CHOOSER),
            android.app.Instrumentation.ActivityResult(android.app.Activity.RESULT_CANCELED, null), true)
        try {
            ui.onNodeWithText(english.getString(R.string.browser_share)).performClick()
            ui.waitUntil(5_000) { launches.isNotEmpty() && ui.onAllNodesWithText(english.getString(R.string.browser_add_bookmark)).fetchSemanticsNodes().isEmpty() }
            val outer = launches.singleOrNull()
            @Suppress("DEPRECATION") val nested = outer?.getParcelableExtra<android.content.Intent>(android.content.Intent.EXTRA_INTENT)
            observe("share", mapOf("launches" to launches.size, "fallbackMonitor" to monitor.hits,
                "outerAction" to (outer?.action ?: "none"), "action" to (nested?.action ?: "none"),
                "type" to (nested?.type ?: "none"), "text" to (nested?.getStringExtra(android.content.Intent.EXTRA_TEXT) ?: "none")))
        } finally { instrumentation.removeMonitor(monitor) }
    }
    @Test fun findAndZoomBars() {
        loadPage()
        menuAction(R.string.browser_find_in_page)
        observe("find-empty")
        capture("find-empty")
        ui.onNode(hasSetTextAction()).performTextReplacement("alpha")
        ui.waitUntil(5_000) { ui.onAllNodesWithText(english.getString(R.string.browser_find_count, 1, 3)).fetchSemanticsNodes().isNotEmpty() }
        observe("find-matches")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_find_next)).performClick()
        observe("find-next")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_find_done)).performClick()
        menuAction(R.string.browser_zoom)
        observe("zoom",mapOf("textZoom" to webZoom()))
        capture("zoom")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_zoom_in)).performClick()
        observe("zoom-in",mapOf("textZoom" to webZoom()))
        ui.onNodeWithContentDescription(english.getString(R.string.browser_zoom_out)).performClick()
        observe("zoom-out",mapOf("textZoom" to webZoom()))
    }

    @Test fun tabsCreateAndClose() {
        mount()
        ui.onNodeWithTag("browser.tabs").performClick()
        observe("tabs")
        capture("tabs")
        ui.onNode(hasText(english.getString(R.string.browser_new_tab)) and SemanticsMatcher.expectValue(SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button)).performClick()
        ui.waitUntil(5_000) { pool.tabs.value.size == 2 }
        observe("new-tab")
        ui.onNodeWithTag("browser.tabs").performClick()
        observe("two-tabs")
        capture("two-tabs")
        val first = pool.tabs.value.first().id
        ui.onNodeWithTag("browser.closeTab.$first").performClick()
        ui.waitUntil(5_000) { pool.tabs.value.size == 1 }
        observe("close-first-tab")
        val last = pool.tabs.value.single().id
        ui.onNodeWithTag("browser.closeTab.$last").performClick()
        ui.waitUntil(5_000) { pool.tabs.value.size == 1 && pool.tabs.value.single().id != last }
        observe("close-last-tab")
        androidx.test.espresso.Espresso.pressBack()
        observe("tabs-back")
    }
    @Test fun menuChildSheetsReturnToPanel() {
        mount()
        for ((name, resource) in listOf("history" to R.string.browser_history_action,
            "downloads" to R.string.browser_downloads_title, "bookmarks" to R.string.browser_bookmarks,
            "settings" to R.string.settings_title)) {
            menuAction(resource)
            observe("child-$name")
            capture("child-$name")
            androidx.test.espresso.Espresso.pressBack()
            observe("return-$name")
        }
    }
    @Test fun clearDataConfirmation() {
        loadPage()
        val address = "http://127.0.0.1:${pages.port}/first"
        val cookies = android.webkit.CookieManager.getInstance()
        val ready = java.util.concurrent.CountDownLatch(1)
        instrumentation.runOnMainSync { cookies.setCookie(address,"browser-panel-fixture=present; Path=/") { ready.countDown() } }
        assertTrue(ready.await(3,java.util.concurrent.TimeUnit.SECONDS))
        assertTrue(cookies.getCookie(address).orEmpty().contains("browser-panel-fixture"))
        ui.onNodeWithContentDescription(english.getString(R.string.browser_fire)).performClick()
        observe("fire-confirm")
        capture("fire-confirm")
        ui.onNodeWithText(english.getString(R.string.cancel)).performClick()
        observe("fire-cancel",mapOf("cookiePresent" to cookies.getCookie(address).orEmpty().contains("browser-panel-fixture")))
        val previousView = pool.tabs.value.first().manager.webView
        ui.onNodeWithContentDescription(english.getString(R.string.browser_fire)).performClick()
        ui.onNodeWithText(english.getString(R.string.browser_settings_clear)).performClick()
        ui.waitUntil(5_000) { pool.tabs.value.size == 1 && pool.tabs.value.first().manager.webView !== previousView }
        ui.waitUntil(5_000) { !cookies.getCookie(address).orEmpty().contains("browser-panel-fixture") }
        observe("fire-cleared",mapOf("cookiePresent" to cookies.getCookie(address).orEmpty().contains("browser-panel-fixture"),
            "historyCount" to BrowserHistoryStore.getInstance(english).getEntries().size))
    }

    private fun awaitPage(title: String) {
        ui.waitUntil(10_000) {
            var ready = false
            instrumentation.runOnMainSync { ready = pool.tabs.value.firstOrNull { it.id == pool.selectedTabId.value }?.manager?.webView?.title == title }
            ready
        }
        ui.waitForIdle()
    }
    private fun pageAddress(): String {
        var result = ""
        instrumentation.runOnMainSync { result = pool.tabs.value.first { it.id == pool.selectedTabId.value }.manager.webView.url.orEmpty() }
        return result
    }
    @Test fun navigationAndHardwareBack() {
        loadPage()
        fun historySnapshot(name: String) {
            var snapshot = emptyMap<String, Any>()
            instrumentation.runOnMainSync {
                val manager = pool.tabs.value.single().manager
                val view = manager.webView
                val history = view.copyBackForwardList()
                snapshot = mapOf("url" to view.url.orEmpty(), "nativeBack" to view.canGoBack(),
                    "nativeForward" to view.canGoForward(), "managerBack" to manager.canGoBack.value,
                    "historyIndex" to history.currentIndex,
                    "historyUrls" to (0 until history.size).joinToString("|") { history.getItemAtIndex(it).url },
                    "class" to view.javaClass.name,
                    "backOwner" to view.javaClass.getMethod("canGoBack").declaringClass.name)
            }
            observe(name, snapshot)
        }
        Thread.sleep(500)
        historySnapshot("navigation-first")
        instrumentation.runOnMainSync { pool.tabs.value.single().manager.webView.evaluateJavascript("document.querySelector('a').click()", null) }
        awaitPage("Second Fixture Page")
        Thread.sleep(1_000)
        historySnapshot("navigation-link")
        ui.onNodeWithTag("browser.address").performClick()
        ui.onNode(hasSetTextAction()).performTextReplacement("http://127.0.0.1:${pages.port}/first")
        ui.onNode(hasSetTextAction()).performImeAction()
        awaitPage("Fixture Browser Page")
        Thread.sleep(1_000)
        historySnapshot("navigation-address")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_nav_back)).performClick()
        Thread.sleep(1_000)
        historySnapshot("navigation-back")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_nav_forward)).performClick()
        Thread.sleep(1_000)
        historySnapshot("navigation-forward")
        androidx.test.espresso.Espresso.pressBack()
        observe("hardware-back-loaded", mapOf("url" to pageAddress()))
    }
    @Test fun agentBusyAndTakeover() {
        instrumentation.runOnMainSync {
            pool.ensureTabForUI()
            val field = BrowserTabPool::class.java.getDeclaredField("_tabs").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST")
            val state = field.get(pool) as kotlinx.coroutines.flow.MutableStateFlow<List<BrowserTabPool.Tab>>
            state.value = state.value.map { it.copy(inUse = true) }
        }
        mount(awaitIdle = false)
        Thread.sleep(1_000)
        observe("agent-busy", mapOf("busy" to pool.isAgentBusy), fromNative = true)
        capture("agent-busy")
        nativeClickText(english.getString(R.string.browser_takeover))
        Thread.sleep(1_000)
        observe("agent-takeover", mapOf("busy" to pool.isAgentBusy), fromNative = true)
        capture("agent-takeover")
    }
    private fun tapPageLink() {
        val position = java.util.concurrent.atomic.AtomicReference<Pair<Float,Float>>()
        val ready = java.util.concurrent.CountDownLatch(1)
        instrumentation.runOnMainSync {
            val view = pool.tabs.value.single().manager.webView
            view.evaluateJavascript("(() => { const r = document.querySelector('a').getBoundingClientRect(); return [r.x+r.width/2,r.y+r.height/2,innerWidth]; })()") { raw ->
                val values = org.json.JSONArray(raw)
                val scale = view.width / values.getDouble(2)
                val origin = IntArray(2); view.getLocationOnScreen(origin)
                position.set((origin[0] + values.getDouble(0) * scale).toFloat() to (origin[1] + values.getDouble(1) * scale).toFloat())
                ready.countDown()
            }
        }
        assertTrue(ready.await(5,java.util.concurrent.TimeUnit.SECONDS))
        val (x,y) = requireNotNull(position.get())
        tapScreen(x,y)
    }
    @Test fun nativePageLinkNavigation() {
        loadPage()
        tapPageLink()
        awaitPage("Second Fixture Page")
        ui.waitUntil(5_000) { pool.tabs.value.single().manager.canGoBack.value }
        observe("gesture-second", mapOf("url" to pageAddress()))
        ui.onNodeWithContentDescription(english.getString(R.string.browser_nav_back)).performClick()
        awaitPage("Fixture Browser Page")
        observe("gesture-back", mapOf("url" to pageAddress()))
        ui.onNodeWithContentDescription(english.getString(R.string.browser_nav_forward)).performClick()
        awaitPage("Second Fixture Page")
        observe("gesture-forward", mapOf("url" to pageAddress()))
    }
    @Test fun zoomBoundsAndPersistence() {
        loadPage()
        menuAction(R.string.browser_zoom)
        repeat(30) { ui.onNodeWithContentDescription(english.getString(R.string.browser_zoom_in)).performClick() }
        observe("zoom-upper", mapOf("textZoom" to webZoom()))
        capture("zoom-upper")
        repeat(40) { ui.onNodeWithContentDescription(english.getString(R.string.browser_zoom_out)).performClick() }
        observe("zoom-lower", mapOf("textZoom" to webZoom()))
        capture("zoom-lower")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_find_done)).performClick()
        observe("zoom-closed", mapOf("textZoom" to webZoom()))
        menuAction(R.string.browser_zoom)
        observe("zoom-reopened", mapOf("textZoom" to webZoom()))
    }
    @Test fun findPreviousAndNoMatch() {
        loadPage()
        menuAction(R.string.browser_find_in_page)
        ui.onNode(hasSetTextAction()).performTextReplacement("alpha")
        ui.waitUntil(5_000) { ui.onAllNodesWithText(english.getString(R.string.browser_find_count, 1, 3)).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription(english.getString(R.string.browser_find_previous)).performClick()
        observe("find-previous")
        ui.onNode(hasSetTextAction()).performTextReplacement("no fixture matches")
        ui.waitUntil(5_000) { ui.onAllNodesWithText(english.getString(R.string.browser_find_no_matches)).fetchSemanticsNodes().isNotEmpty() }
        observe("find-none")
        capture("find-none")
    }
    @Test fun addressEditAndCancel() {
        loadPage()
        ui.onNodeWithTag("browser.address").performClick()
        val selection = ui.onNode(hasSetTextAction()).fetchSemanticsNode().config.getOrNull(SemanticsProperties.TextSelectionRange)
        observe("address-edit",mapOf("selectionStart" to (selection?.start ?: -1), "selectionEndOffset" to ((selection?.end ?: -1) - pageAddress().length),
            "selectionAll" to (selection?.length == pageAddress().length)))
        capture("address-edit")
        ui.onNodeWithContentDescription(english.getString(R.string.browser_clear_address)).performClick()
        observe("address-cleared")
        ui.onNodeWithContentDescription(english.getString(R.string.cancel)).performClick()
        observe("address-cancelled",mapOf("url" to pageAddress()))
    }
    @Test fun optionalCallbacks() {
        mount(callbacks = false)
        observe("no-callbacks")
        ui.onNodeWithTag("browser.askSenko").assertDoesNotExist()
        ui.onNodeWithTag("browser.menu").performClick()
        observe("no-callbacks-menu")
        capture("no-callbacks-menu")
    }
    @Test fun bookmarkAndStartPage() {
        val store = com.usesenko.app.browser.BrowserBookmarkStore.getInstance(english)
        val url = "http://127.0.0.1:${pages.port}/first"
        try {
            loadPage()
            menuAction(R.string.browser_add_bookmark)
            observe("bookmark-added",mapOf("bookmarked" to store.contains(url)))
            menuAction(R.string.browser_bookmarks)
            observe("bookmark-list")
            capture("bookmark-list")
            androidx.test.espresso.Espresso.pressBack()
            menuAction(R.string.browser_new_tab)
            observe("start-bookmarked")
            capture("start-bookmarked")
        } finally { instrumentation.runOnMainSync { store.remove(url) } }
    }

    @Test fun suggestionFillAndEditingAskMenu() {
        mount()
        ui.onNodeWithTag("browser.address").performClick()
        ui.onNode(hasSetTextAction()).performTextReplacement("Fixture query")
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Fixture suggestion").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription(english.getString(R.string.browser_edit_search)).performClick()
        observe("suggestion-filled")
        ui.onNodeWithTag("browser.askSenko").performClick()
        ui.waitUntil(10_000) { panelShown() }
        capture("editing-ask-panel")
    }
    @Test fun bookmarkOpenAndDelete() {
        val store = com.usesenko.app.browser.BrowserBookmarkStore.getInstance(english)
        val url = "http://127.0.0.1:${pages.port}/first"
        try {
            loadPage()
            menuAction(R.string.browser_add_bookmark)
            menuAction(R.string.browser_new_tab)
            ui.onAllNodesWithText("127.0.0.1").onFirst().performClick()
            awaitPage("Fixture Browser Page")
            observe("favorite-open", mapOf("url" to pageAddress()))
            menuAction(R.string.browser_bookmarks)
            ui.onNodeWithContentDescription(english.getString(R.string.browser_delete_bookmark)).performClick()
            observe("bookmark-deleted", mapOf("bookmarked" to store.contains(url)))
        } finally { instrumentation.runOnMainSync { store.remove(url) } }
    }
    @Test fun desktopToggle() {
        loadPage()
        val before = pool.currentUserAgentProfile.value
        try {
            menuAction(R.string.browser_desktop_site)
            ui.waitUntil(5_000) { pool.currentUserAgentProfile.value == com.usesenko.app.browser.UserAgentProfile.DESKTOP_CHROME }
            observe("desktop-toggle",mapOf("profile" to pool.currentUserAgentProfile.value.name,
                "viewportWidth" to pool.resolvedViewportSize().first))
            menuAction(R.string.browser_mobile_site)
            ui.waitUntil(5_000) { pool.currentUserAgentProfile.value == com.usesenko.app.browser.UserAgentProfile.MOBILE_CHROME }
            observe("mobile-toggle",mapOf("profile" to pool.currentUserAgentProfile.value.name,
                "viewportWidth" to pool.resolvedViewportSize().first))
        } finally { instrumentation.runOnMainSync { pool.setUserAgentFromUI(before) } }
    }
    @Test fun downloadsCountAndSeen() {
        mount()
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_downloads").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST")
            val state = field.get(pool) as kotlinx.coroutines.flow.MutableStateFlow<List<BrowserTabPool.DownloadEntry>>
            state.value = listOf(
                BrowserTabPool.DownloadEntry(701, "fixture-one.txt", null, 42, 42, BrowserTabPool.DownloadState.COMPLETED, startedAt = 0),
                BrowserTabPool.DownloadEntry(702, "fixture-two.txt", null, 42, 42, BrowserTabPool.DownloadState.COMPLETED, startedAt = 0))
        }
        observe("download-badge")
        capture("download-badge")
        ui.onNodeWithTag("browser.menu").performClick()
        observe("download-menu")
        ui.onNode(hasText(english.getString(R.string.browser_downloads_title), substring = true)).performClick()
        ui.waitUntil(5_000) { pool.downloads.value.all { it.seen } }
        observe("download-seen",mapOf("seen" to pool.downloads.value.all { it.seen }))
        androidx.test.espresso.Espresso.pressBack()
        observe("download-badge-cleared")
        capture("download-badge-cleared")
    }

    @Test fun startPageDomainLabels() {
        mount()
        val facade = sequenceOf("BrowserSheetKt", "BrowserPanelKt").mapNotNull { name ->
            runCatching { Class.forName("com.usesenko.app.ui.browser.$name") }.getOrNull()
        }.first { type -> type.declaredMethods.any { it.name == "startPageDomain" } }
        val formatter = facade.getDeclaredMethod("startPageDomain", String::class.java).apply { isAccessible = true }
        val inputs = listOf("", "www.example.com", "WWW.Example.COM", "m.example.com", "mobile.example.com",
            "www.m.example.com", "localhost", "127.0.0.1", "127.0.0.1:8080", "example.com:443", "www.",
            "  www.example.com  ", "https://www.example.com/path", "about:blank", "a.b.example.co.uk",
            "www.xn--bcher-kva.example", "www.bücher.example", "EXAMPLE.COM", "[::1]", "www.www.example.com")
        observe("domain-labels", inputs.mapIndexed { index, value ->
            "case-$index" to (formatter.invoke(null, value) as String)
        }.toMap())
    }

    private fun nativeClickDescription(text: String) {
        val node = nativeNodes().first { n -> n.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty().contains(text) }
        var point = androidx.compose.ui.geometry.Offset.Zero
        instrumentation.runOnMainSync { point = node.boundsInWindow.center }
        tapScreen(point.x, point.y)
    }
    @Test fun loadingAndStop() {
        loadPage()
        try {
            ui.onNodeWithTag("browser.address").performClick()
            ui.onNode(hasSetTextAction()).performTextReplacement("http://127.0.0.1:${pages.port}/slow")
            ui.onNode(hasSetTextAction()).performImeAction()
            assertTrue(pages.slowStarted.await(5,java.util.concurrent.TimeUnit.SECONDS))
            Thread.sleep(500)
            observe("loading",mapOf("loading" to pool.tabs.value.single().manager.isLoading.value),fromNative = true)
            capture("loading")
            nativeClickDescription(english.getString(R.string.browser_stop))
            Thread.sleep(500)
            observe("loading-stopped",mapOf("loading" to pool.tabs.value.single().manager.isLoading.value),fromNative = true)
        } finally { pages.releaseSlow.countDown() }
    }
    @Test fun activeDownloadIndicator() {
        loadPage()
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_activeDownload").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST")
            val state = field.get(pool) as kotlinx.coroutines.flow.MutableStateFlow<BrowserTabPool.DownloadUiState?>
            state.value = BrowserTabPool.DownloadUiState("fixture-download.zip",0.25f)
        }
        Thread.sleep(500)
        observe("active-download",fromNative = true)
        capture("active-download")
    }
    @Test fun takeoverWithAnotherBusyTab() {
        mount()
        val tabReady = java.util.concurrent.CountDownLatch(1)
        ui.activity.lifecycleScope.launch { pool.newTabFromUI(); tabReady.countDown() }
        assertTrue(tabReady.await(5,java.util.concurrent.TimeUnit.SECONDS))
        ui.waitUntil(5_000) { pool.tabs.value.size == 2 }
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_tabs").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST")
            val state = field.get(pool) as kotlinx.coroutines.flow.MutableStateFlow<List<BrowserTabPool.Tab>>
            state.value = state.value.map { it.copy(inUse = true) }
        }
        Thread.sleep(1_000)
        observe("agent-two-busy",mapOf("busy" to pool.isAgentBusy,"inUse" to pool.tabs.value.joinToString { it.inUse.toString() }),fromNative = true)
        capture("agent-two-busy")
        nativeClickText(english.getString(R.string.browser_takeover))
        Thread.sleep(500)
        observe("agent-two-takeover",mapOf("busy" to pool.isAgentBusy,"inUse" to pool.tabs.value.joinToString { it.inUse.toString() }),fromNative = true)
        capture("agent-two-takeover")
        nativeClickDescription(english.getString(R.string.browser_menu))
        Thread.sleep(500)
        observe("agent-two-menu",fromNative = true)
    }
    @Test fun suggestionAskCallback() {
        mount()
        ui.onNodeWithTag("browser.address").performClick()
        ui.onNode(hasSetTextAction()).performTextReplacement("Fixture query")
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Fixture suggestion").fetchSemanticsNodes().isNotEmpty() }
        Thread.sleep(400)
        nativeClickText("Fixture query")
        // The query goes in the panel's composer, unsent.
        ui.waitUntil(10_000) { panelShown() }
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Fixture query", substring = true, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
    }
    @Test fun menuAskAction() {
        loadPage()
        ui.onNodeWithTag("browser.menu").performClick()
        ui.onNodeWithTag("browser.menu.askSenko").performClick()
        ui.waitUntil(10_000) { panelShown() }
        capture("menu-ask-action")
    }

    @Test fun askOnlyMenu() {
        mount(chatsEnabled = false)
        ui.onNodeWithTag("browser.menu").performClick()
        ui.onNodeWithTag("browser.menu.chats").assertDoesNotExist()
        ui.onNodeWithTag("browser.menu.askSenko").assertExists()
        capture("ask-only-menu")
    }
    @Test fun busySystemBackPreservesPage() {
        loadPage()
        tapPageLink()
        awaitPage("Second Fixture Page")
        ui.waitUntil(5_000) { pool.tabs.value.single().manager.canGoBack.value }
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_tabs").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST")
            val state = field.get(pool) as kotlinx.coroutines.flow.MutableStateFlow<List<BrowserTabPool.Tab>>
            state.value = state.value.map { it.copy(inUse = true) }
        }
        Thread.sleep(500)
        assertTrue(pool.isAgentBusy)
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        Thread.sleep(500)
        observe("busy-system-back", mapOf("url" to pageAddress(), "busy" to pool.isAgentBusy,
            "canGoBack" to pool.tabs.value.single().manager.canGoBack.value), fromNative = true)
    }

    @Test fun historyClearRefreshesStartPage() {
        loadPage()
        menuAction(R.string.browser_new_tab)
        ui.waitUntil(5_000) { pool.tabs.value.size == 2 }
        observe("history-before-clear")
        menuAction(R.string.browser_history_action)
        ui.onNodeWithText(english.getString(R.string.browser_history_clear)).performClick()
        ui.onNode(hasText(english.getString(R.string.browser_history_clear)) and hasClickAction() and
            hasAnyAncestor(isDialog() and hasAnyDescendant(hasText(english.getString(R.string.browser_history_clear_dialog_title))))).performClick()
        ui.onNodeWithText(english.getString(R.string.browser_history_done)).performClick()
        ui.waitForIdle()
        observe("history-after-clear", mapOf("historyCount" to BrowserHistoryStore.getInstance(english).getEntries().size))
    }

    private fun tabChangeClosesControl(control: Int, name: String) {
        loadPage()
        val firstId = pool.selectedTabId.value
        menuAction(control)
        ui.onNodeWithTag("browser.tabs").performClick()
        ui.onNode(hasText(english.getString(R.string.browser_new_tab)) and
            SemanticsMatcher.expectValue(SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button)).performClick()
        ui.waitUntil(5_000) { pool.tabs.value.size == 2 && pool.selectedTabId.value != firstId }
        observe("$name-create-tab")
        ui.onNodeWithTag("browser.tabs").performClick()
        ui.onNodeWithText("Fixture Browser Page").performClick()
        ui.waitUntil(5_000) { pool.selectedTabId.value == firstId }
        menuAction(control)
        ui.onNodeWithTag("browser.tabs").performClick()
        ui.onNode(hasText(english.getString(R.string.browser_new_tab)) and hasClickAction() and
            SemanticsMatcher.keyIsDefined(SemanticsProperties.Selected)).performClick()
        ui.waitUntil(5_000) { pool.selectedTabId.value != firstId }
        observe("$name-select-tab")
    }

    @Test fun findClosesOnTabChange() { tabChangeClosesControl(R.string.browser_find_in_page, "find") }
    @Test fun zoomClosesOnTabChange() { tabChangeClosesControl(R.string.browser_zoom, "zoom") }

    @Test fun findAndZoomAreExclusive() {
        loadPage()
        menuAction(R.string.browser_find_in_page)
        menuAction(R.string.browser_zoom)
        observe("find-to-zoom")
        menuAction(R.string.browser_find_in_page)
        observe("zoom-to-find")
    }

    @OptIn(androidx.compose.ui.test.ExperimentalTestApi::class)
    @Test fun findKeyboardAdvancesMatches() {
        loadPage()
        menuAction(R.string.browser_find_in_page)
        ui.onNode(hasSetTextAction()).performTextReplacement("alpha")
        fun awaitMatch(index: Int) {
            ui.waitUntil(5_000) { ui.onAllNodesWithText(english.getString(R.string.browser_find_count, index, 3)).fetchSemanticsNodes().isNotEmpty() }
        }
        awaitMatch(1)
        val ime = ui.onNode(hasSetTextAction()).fetchSemanticsNode().config.getOrNull(SemanticsProperties.ImeAction)
        ui.onNode(hasSetTextAction()).performImeAction()
        awaitMatch(2)
        observe("find-ime-next", mapOf("findIme" to ime.toString()))
        ui.onNode(hasSetTextAction()).performKeyInput { pressKey(androidx.compose.ui.input.key.Key.Enter) }
        awaitMatch(3)
        observe("find-enter-next")
        ui.onNode(hasSetTextAction()).performKeyInput { pressKey(androidx.compose.ui.input.key.Key.Enter) }
        awaitMatch(1)
        observe("find-enter-wrap")
    }

    @Test fun unknownDownloadShowsIndeterminateProgress() {
        loadPage()
        instrumentation.runOnMainSync {
            val field = BrowserTabPool::class.java.getDeclaredField("_activeDownload").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST")
            val state = field.get(pool) as kotlinx.coroutines.flow.MutableStateFlow<BrowserTabPool.DownloadUiState?>
            state.value = BrowserTabPool.DownloadUiState("fixture-unknown.zip", -1f)
        }
        Thread.sleep(500)
        val indicators = nativeNodes().mapNotNull { it.config.getOrNull(SemanticsProperties.ProgressBarRangeInfo) }
        observe("unknown-download", mapOf("indicators" to indicators.size,
            "indeterminate" to indicators.count { it == androidx.compose.ui.semantics.ProgressBarRangeInfo.Indeterminate }), fromNative = true)
    }

    @OptIn(androidx.compose.ui.test.ExperimentalTestApi::class)
    @Test fun physicalKeyboardEditing() {
        mount()
        ui.onNodeWithTag("browser.address").performClick()
        val ime = ui.onNode(hasSetTextAction()).fetchSemanticsNode().config.getOrNull(SemanticsProperties.ImeAction)
        ui.onNode(hasSetTextAction()).performTextReplacement("Fixture query")
        ui.onNode(hasSetTextAction()).performKeyInput { pressKey(androidx.compose.ui.input.key.Key.Escape) }
        Thread.sleep(300)
        observe("keyboard-escape",mapOf("addressIme" to ime.toString()))
    }
    private fun evaluate(script: String): String {
        var result = ""
        val ready = java.util.concurrent.CountDownLatch(1)
        instrumentation.runOnMainSync {
            val view = pool.tabs.value.first { it.id == pool.selectedTabId.value }.manager.webView
            view.evaluateJavascript(script) { result = it; ready.countDown() }
        }
        assertTrue(ready.await(5,java.util.concurrent.TimeUnit.SECONDS))
        return result
    }
    @Test fun clearSiteStorage() {
        loadPage()
        assertEquals("\"fixture\"", evaluate("localStorage.setItem('browser-panel-storage','fixture'); localStorage.getItem('browser-panel-storage')"))
        val previousManager = pool.tabs.value.single().manager
        val previous = previousManager.webView
        ui.onNodeWithContentDescription(english.getString(R.string.browser_fire)).performClick()
        ui.onNodeWithText(english.getString(R.string.browser_settings_clear)).performClick()
        ui.waitUntil(5_000) { pool.tabs.value.size == 1 && pool.tabs.value.single().manager.webView !== previous }
        ui.waitUntil(5_000) { ui.onAllNodesWithText("senko").fetchSemanticsNodes().isNotEmpty() && ui.onAllNodesWithText(english.getString(R.string.browser_fire_title)).fetchSemanticsNodes().isEmpty() }
        Thread.sleep(300)
        ui.onNodeWithTag("browser.address").performClick()
        ui.onNode(hasSetTextAction()).performTextReplacement("http://127.0.0.1:${pages.port}/second")
        ui.onNode(hasSetTextAction()).performImeAction()
        Thread.sleep(1_000)
        checkObservation("fire-reopen-routing", JSONObject(mapOf(
            "newURL" to pageAddress().replace(":${pages.port}", ":PORT"),
            "oldURL" to previousManager.currentURL.value.replace(":${pages.port}", ":PORT"))))
        if (arguments.getString("browserPanelRecord") == "true") {
            // Preserve the original stale-manager failure above, then characterize the
            // expected post-navigation presentation/storage through the public native API.
            instrumentation.runOnMainSync { pool.tabs.value.single().manager.loadURL("http://127.0.0.1:${pages.port}/second") }
        }
        awaitPage("Second Fixture Page")
        observe("fire-storage-cleared",mapOf("storage" to evaluate("localStorage.getItem('browser-panel-storage')")))
    }

    @Test fun pageTouchWhileEditing() {
        loadPage()
        ui.onNodeWithTag("browser.address").performClick()
        tapPageLink()
        awaitPage("Second Fixture Page")
        Thread.sleep(300)
        observe("page-touch-editing",mapOf("url" to pageAddress()))
    }

    @Test fun initialPanelAndMenu() {
        mount()
        observe("initial")
        capture("initial")
        ui.onNodeWithTag("browser.menu").performClick()
        observe("menu")
        capture("menu")
    }
    @Test fun askActions() {
        mount()
        ui.onNodeWithTag("browser.askSenko").performClick()
        ui.waitUntil(10_000) { panelShown() }
        capture("ask-panel")
    }
    @Test fun closeCallback() {
        mount()
        ui.onNodeWithContentDescription(english.getString(R.string.browser_close)).performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithTag("browser.address").fetchSemanticsNodes().isEmpty() }
        observe("close")
    }
    @Test fun addressSuggestionsAndBack() {
        mount()
        ui.onNodeWithTag("browser.address").performClick()
        ui.onNode(hasSetTextAction()).performTextReplacement("Fixture query")
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Fixture suggestion").fetchSemanticsNodes().isNotEmpty() }
        observe("suggestions")
        capture("suggestions")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        androidx.test.espresso.Espresso.pressBack()
        observe("editing-back")
    }
}

/** Serves only local deterministic pages; owns and closes every accepted socket. */
private class OwnedPages : java.io.Closeable {
    private val server = java.net.ServerSocket(0, 8, java.net.InetAddress.getByName("127.0.0.1"))
    val port: Int get() = server.localPort
    val slowStarted = java.util.concurrent.CountDownLatch(1)
    val releaseSlow = java.util.concurrent.CountDownLatch(1)
    private val running = java.util.concurrent.atomic.AtomicBoolean(true)
    private val active = java.util.concurrent.atomic.AtomicReference<java.net.Socket?>()
    private val worker = kotlin.concurrent.thread(isDaemon = true, name = "BrowserPanelPages") {
        while (running.get()) {
            runCatching {
                server.accept().use { socket ->
                    active.set(socket)
                    socket.soTimeout = 2_000
                    val input = socket.getInputStream().bufferedReader()
                    val path = input.readLine().orEmpty().split(' ').getOrElse(1) { "/" }
                    while (!input.readLine().isNullOrEmpty()) { }
                    if (path == "/slow") { slowStarted.countDown(); releaseSlow.await(15,java.util.concurrent.TimeUnit.SECONDS) }
                    val title = if (path == "/second") "Second Fixture Page" else "Fixture Browser Page"
                    val html = "<!doctype html><html><head><title>$title</title></head><body><h1>$title</h1><p>Alpha alpha ALPHA</p><a href='/second'>Second fixture page</a></body></html>"
                    val body = if (path == "/favicon.ico") byteArrayOf() else html.toByteArray(Charsets.UTF_8)
                    val status = if (body.isEmpty()) "404 Not Found" else "200 OK"
                    socket.getOutputStream().apply {
                        write("HTTP/1.1 $status\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n".toByteArray())
                        write(body);flush()
                    }
                }
            }
            active.set(null)
        }
    }
    override fun close() {
        running.set(false)
        releaseSlow.countDown()
        active.get()?.close()
        server.close()
        worker.join(2_500)
    }
}
