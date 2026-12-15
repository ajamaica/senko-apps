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
import com.usesenko.app.browser.UserAgentProfile
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test

class BrowserSettingsSheetTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val recomposers = mutableListOf<Recomposer>()
    private val pools = mutableListOf<BrowserTabPool>()
    @Before fun requireIsolatedSandbox() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.browserchecks"
        if (InstrumentationRegistry.getArguments().getString("browserSettingsIsolated") == "true") {
            assertTrue("Requested isolated run must not touch Senko's sandbox", isolated)
        } else {
            org.junit.Assume.assumeTrue("Run with the browser-settings isolation init script", isolated)
        }
        instrumentation.targetContext.getSharedPreferences("browser_prefs", 0).edit().clear().commit()
        val removed = java.util.concurrent.CountDownLatch(1)
        instrumentation.runOnMainSync {
            BrowserHistoryStore.getInstance(instrumentation.targetContext).clear()
            android.webkit.WebStorage.getInstance().deleteAllData()
            android.webkit.CookieManager.getInstance().removeAllCookies { removed.countDown() }
        }
        assertTrue(removed.await(5, java.util.concurrent.TimeUnit.SECONDS))
    }
    @After fun dispose() { instrumentation.runOnMainSync { recomposers.forEach { it.cancel() }; pools.forEach { it.releaseAllTabs() } } }
    private fun facade(): Class<*> = sequenceOf("BrowserSettingsSheetKt", "BrowserPreferencesSheetKt")
        .mapNotNull { runCatching { Class.forName("com.usesenko.app.ui.browser.$it") }.getOrNull() }.first()
    private fun observe(name: String, fields: Map<String, Any>) {
        val actual = JSONObject(fields)
        android.util.Log.i("SenkoBrowserSettingsCheck", "$name|$actual")
        if (InstrumentationRegistry.getArguments().getString("browserSettingsRecord") == "true") return
        val expected = instrumentation.context.assets.open("browser-settings.json").bufferedReader().use { JSONObject(it.readText()).getJSONObject(name) }
        if (InstrumentationRegistry.getArguments().getString("browserSettingsFixHostCookies") == "true") {
            when (name) {
                "cookies-one-cleared", "cookies-after-accessible-clear" -> expected.put("alpha", "none")
                "cookies-after-domain-clear-ui" -> expected.put("labels", expected.getString("labels").split('|').filterNot {
                    it == "alpha.browser-fixture.invalid" || it == "Clear cookies for alpha.browser-fixture.invalid"
                }.joinToString("|"))
            }
        }
        // Viewport now has its own page; the unchanged baseline also counted the timeout field.
        if ((name.startsWith("viewport-") || name.startsWith("preset-")) && expected.has("fields")) {
            expected.put("fields", expected.getString("fields").split('|').dropLast(1).joinToString("|"))
        }
        if (name == "layout") {
            assertEquals(expected.keys().asSequence().toSet(), actual.keys().asSequence().toSet())
            expected.keys().forEach { key ->
                assertEquals(key, expected.getDouble(key), actual.getDouble(key), if (key.endsWith("Left") || key.endsWith("Top")) 0.75 else 0.001)
            }
        } else assertEquals(name, expected.toString(), actual.toString())
    }
    private fun labels(): String = ui.onAllNodes(isRoot(), true).fetchSemanticsNodes().flatMap { root ->
        fun flatten(node: androidx.compose.ui.semantics.SemanticsNode): List<androidx.compose.ui.semantics.SemanticsNode> = listOf(node) + node.children.flatMap(::flatten)
        flatten(root)
    }.flatMap { node -> node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } + node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() }.distinct().sorted().joinToString("|")
    private fun capture(name: String) {
        if (InstrumentationRegistry.getArguments().getString("browserSettingsCapture") != "true") return
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        bitmap.recycle()
        val prefix = InstrumentationRegistry.getArguments().getString("browserSettingsCapturePrefix").orEmpty()
        val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
        chunks.forEachIndexed { index, data -> android.util.Log.i("SenkoWebPreviewPNG", "$prefix$name|$index|$data"); Thread.sleep(3) }
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "$prefix$name|END|${chunks.size}|$hash")
    }
    private fun mount(): Pair<BrowserTabPool, androidx.compose.runtime.MutableState<Boolean>> {
        lateinit var pool: BrowserTabPool
        val shown = mutableStateOf(true)
        ui.activityRule.scenario.onActivity { activity ->
            pool = BrowserTabPool(activity.applicationContext).also(pools::add)
            val context = AndroidUiDispatcher.CurrentThread
            val recomposer = Recomposer(context).also(recomposers::add)
            activity.lifecycleScope.launch(context) { recomposer.runRecomposeAndApplyChanges() }
            activity.setContent(parent = recomposer) { SenkoTheme(darkTheme = false) {
                val colors = androidx.compose.material3.MaterialTheme.colorScheme
                androidx.compose.runtime.LaunchedEffect(Unit) {
                    android.util.Log.i("SenkoBrowserSettingsTree", JSONObject(mapOf(
                        "background" to colors.background.toString(), "surface" to colors.surface.toString(),
                        "onSurface" to colors.onSurface.toString(), "onSurfaceVariant" to colors.onSurfaceVariant.toString(),
                        "primary" to colors.primary.toString(), "primaryContainer" to colors.primaryContainer.toString(),
                        "secondaryContainer" to colors.secondaryContainer.toString(), "tertiaryContainer" to colors.tertiaryContainer.toString()
                    )).toString())
                }
                if (shown.value) BrowserSettingsSheet(pool) { shown.value = false }
            } }
        }
        ui.waitForIdle()
        if (InstrumentationRegistry.getArguments().getString("browserSettingsTree") == "true") {
            ui.onAllNodes(isRoot(), true).fetchSemanticsNodes().forEach { root ->
                fun emit(node: androidx.compose.ui.semantics.SemanticsNode) {
                    val role = node.config.getOrNull(SemanticsProperties.Role)
                    val edit = node.config.getOrNull(SemanticsProperties.EditableText)
                    val text = node.config.getOrNull(SemanticsProperties.Text).orEmpty().joinToString("|") { it.text }
                    if (role != null || edit != null || text.isNotEmpty()) {
                        android.util.Log.i("SenkoBrowserSettingsTree", JSONObject(mapOf(
                            "id" to node.id, "parent" to (node.parent?.id ?: -1), "role" to (role?.toString() ?: ""),
                            "text" to text, "edit" to (edit?.text ?: ""),
                            "selected" to (node.config.getOrNull(SemanticsProperties.Selected)?.toString() ?: ""),
                            "bounds" to node.boundsInRoot.toString()
                        )).toString())
                    }
                    node.children.forEach(::emit)
                }
                emit(root)
            }
        }
        return pool to shown
    }
    @Test fun originalUserAgentFormatting() {
        val display = facade().getDeclaredMethod("displayUA", UserAgentProfile::class.java, String::class.java, String::class.java).apply { isAccessible = true }
        val values = linkedMapOf<String, Any>()
        for (profile in UserAgentProfile.entries) {
            for ((name, custom) in listOf("empty" to "", "blank" to "   ", "custom" to "Fixture-UA/1.0")) {
                values[profile.name+"-"+name] = display.invoke(null, profile, custom, "NOT SET") as String
            }
        }
        observe("ua-format", values)
    }
    @Test fun originalWidthWarnings() {
        val warning = facade().getDeclaredMethod("uaMismatchWarning", UserAgentProfile::class.java, String::class.java).apply { isAccessible = true }
        val values = linkedMapOf<String, Any>()
        for (profile in UserAgentProfile.entries) for (width in listOf("", "garbage", "-1", "0", "199", "200", "767", "768", "769", "4096", "4097", "999999999999", " 400 ")) {
            val id = warning.invoke(null, profile, width) as? Int
            values[profile.name+":"+width] = id?.let { ui.activity.resources.getResourceEntryName(it) } ?: "none"
        }
        observe("ua-width-warning", values)
    }

    private fun openPage(title: Int) {
        ui.onNode(hasText(label(title)) and hasClickAction()).performClick()
        ui.waitForIdle()
        ui.onNodeWithContentDescription(label(R.string.back)).assertExists()
    }

    private fun selectRadio(index: Int) = ui.onAllNodes(SemanticsMatcher.expectValue(SemanticsProperties.Role, androidx.compose.ui.semantics.Role.RadioButton), true)[index].performScrollTo().performClick()
    private fun hideKeyboard() {
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        ui.waitForIdle()
    }
    private fun poolState(pool: BrowserTabPool): Map<String, Any> {
        val preferences = ui.activity.getSharedPreferences("browser_prefs", 0)
        val viewport = pool.resolvedViewportSize()
        return mapOf("profile" to pool.currentUserAgentProfile.value.name,
            "storedProfile" to preferences.getString("user_agent_profile", "unset").orEmpty(),
            "customUA" to preferences.getString("custom_user_agent", "unset").orEmpty(),
            "resolvedWidth" to viewport.first, "resolvedHeight" to viewport.second)
    }
    @Test fun selectProfilesAndEditCustomAgent() {
        val (pool, _) = mount()
        openPage(R.string.browser_settings_user_agent)
        selectRadio(1)
        ui.waitUntil(5_000) { pool.currentUserAgentProfile.value == UserAgentProfile.DESKTOP_CHROME }
        observe("profile-desktop", ui.runOnIdle { poolState(pool) })
        selectRadio(2)
        ui.waitUntil(5_000) { pool.currentUserAgentProfile.value == UserAgentProfile.CUSTOM }
        ui.onAllNodes(hasSetTextAction()).onFirst().performTextReplacement("Fixture-UA/2.0")
        hideKeyboard()
        observe("profile-custom", ui.runOnIdle { poolState(pool) })
        capture("browser-custom-agent")
        detailedStyles()
        selectRadio(0)
        ui.waitUntil(5_000) { pool.currentUserAgentProfile.value == UserAgentProfile.MOBILE_CHROME }
        observe("profile-mobile", ui.runOnIdle { poolState(pool) })
    }
    @Test fun customAgentApplyUpdatesLiveTab() {
        val (pool, _) = mount()
        openPage(R.string.browser_settings_user_agent)
        lateinit var tab: BrowserTabPool.Tab
        instrumentation.runOnMainSync { tab = pool.ensureTabForUI() }
        fun agent() = ui.runOnIdle { tab.manager.webView.settings.userAgentString }
        observe("live-ua-initial", mapOf("agent" to agent()))
        selectRadio(1)
        observe("live-ua-desktop", mapOf("agent" to agent()))
        selectRadio(2)
        observe("live-ua-custom-empty", mapOf("agent" to agent()))
        field(R.string.browser_settings_custom_ua_label).performTextReplacement("Fixture-UA/3.0")
        hideKeyboard()
        observe("live-ua-before-apply", mapOf("agent" to agent()))
        settledClick(ui.onAllNodes(hasText(label(R.string.browser_settings_apply)) and hasClickAction()).onFirst())
        observe("live-ua-after-apply", mapOf("agent" to agent()))
    }

    @Test fun timeoutInputAndBounds() {
        val (pool, _) = mount()
        openPage(R.string.browser_settings_idle_timeout)
        for ((index, input) in listOf("", "abc", "-1", "0", "1", "241", "240", "99999999999", " 20 ").withIndex()) {
            ui.onNode(hasSetTextAction()).performScrollTo().performTextReplacement(input)
            hideKeyboard()
            val apply = ui.onNode(hasText(ui.activity.getString(R.string.browser_settings_apply)) and hasClickAction()).performScrollTo()
            val enabled = apply.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Disabled) == null
            if (enabled) apply.performClick()
            ui.waitForIdle()
            val field = ui.onNode(hasSetTextAction()).fetchSemanticsNode().config[SemanticsProperties.EditableText].text
            observe("timeout-"+index, mapOf("input" to input, "enabled" to enabled, "field" to field, "stored" to pool.idleTimeoutMinutes))
        }
    }


    private fun label(id: Int) = ui.activity.getString(id)
    // A field's name is its label (SenkoField) or, on a search field, its placeholder given as the content description.
    private fun field(id: Int) = ui.onNode(hasSetTextAction() and (hasText(label(id)) or hasContentDescription(label(id))))
    private fun settledClick(node: SemanticsNodeInteraction) {
        node.performScrollTo()
        var previous = node.fetchSemanticsNode().boundsInWindow
        var stable = 0
        for (attempt in 0 until 30) {
            instrumentation.waitForIdleSync()
            Thread.sleep(50)
            val current = node.fetchSemanticsNode().boundsInWindow
            if (current == previous) stable++ else stable = 0
            previous = current
            if (stable >= 3) break
        }
        node.assertIsDisplayed().performClick()
        ui.waitForIdle()
    }
    private fun viewportState(pool: BrowserTabPool): Map<String, Any> {
        val values = ui.runOnIdle { pool.customViewportWidth.value to pool.customViewportHeight.value }
        val fields = ui.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().map { it.config[SemanticsProperties.EditableText].text }
        return mapOf("width" to values.first, "height" to values.second, "fields" to fields.joinToString("|"))
    }
    @Test fun viewportPresetsAndReset() {
        val (pool, _) = mount()
        openPage(R.string.browser_viewport_title)
        selectRadio(1)
        observe("viewport-editor", viewportState(pool))
        capture("browser-viewport-editor")
        for ((name, id) in listOf("phone" to R.string.browser_viewport_preset_phone,
            "phone-pro" to R.string.browser_viewport_preset_phone_pro, "tablet" to R.string.browser_viewport_preset_tablet,
            "laptop" to R.string.browser_viewport_preset_laptop, "desktop" to R.string.browser_viewport_preset_desktop,
            "full-hd" to R.string.browser_viewport_preset_full_hd)) {
            settledClick(ui.onNode(hasText(label(id)) and hasClickAction()))
            Thread.sleep(200)
            observe("preset-"+name, viewportState(pool))
            if (name == "desktop") { Thread.sleep(1_000); capture("browser-desktop-preset"); detailedStyles() }
        }
        selectRadio(0)
        ui.waitUntil(5_000) { pool.customViewportWidth.value == 0 && pool.customViewportHeight.value == 0 }
        observe("viewport-reset", viewportState(pool))
    }
    @Test fun appliedViewportSurvivesBackAndSheetDismissalDuringReload() {
        val (pool, shown) = mount()
        val first = kotlinx.coroutines.runBlocking { requireNotNull(pool.newTabFromUI()) }
        val second = kotlinx.coroutines.runBlocking { requireNotNull(pool.newTabFromUI()) }
        val holdReload = java.util.concurrent.atomic.AtomicBoolean(false)
        val reloadStarted = java.util.concurrent.CountDownLatch(1)
        val releaseReload = java.util.concurrent.CountDownLatch(1)
        val fixtureURL = "https://viewport.browser-fixture.invalid/"
        ui.runOnIdle {
            val web = first.manager.webView
            val original = web.webViewClient
            web.webViewClient = object : android.webkit.WebViewClient() {
                override fun onPageStarted(view: android.webkit.WebView, url: String?, favicon: android.graphics.Bitmap?) = original.onPageStarted(view, url, favicon)
                override fun onPageFinished(view: android.webkit.WebView, url: String?) = original.onPageFinished(view, url)
                override fun shouldInterceptRequest(view: android.webkit.WebView, request: android.webkit.WebResourceRequest): android.webkit.WebResourceResponse {
                    if (request.isForMainFrame && holdReload.get()) {
                        reloadStarted.countDown()
                        check(releaseReload.await(20, java.util.concurrent.TimeUnit.SECONDS))
                    }
                    return android.webkit.WebResourceResponse("text/html", "UTF-8",
                        java.io.ByteArrayInputStream("<html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head><body>Fixture</body></html>".toByteArray()))
                }
            }
            first.manager.loadURL(fixtureURL)
        }
        ui.waitUntil(10_000) { first.manager.currentURL.value == fixtureURL && !first.manager.isLoading.value }
        try {
            openPage(R.string.browser_viewport_title)
            selectRadio(1)
            holdReload.set(true)
            settledClick(ui.onNode(hasText(label(R.string.browser_viewport_preset_tablet)) and hasClickAction()))
            assertTrue("First tab reload is held", reloadStarted.await(5, java.util.concurrent.TimeUnit.SECONDS))
            // Dispose the detail, then the whole sheet while the first tab is still waiting.
            ui.onNodeWithContentDescription(label(R.string.back)).performClick()
            ui.onNodeWithContentDescription(label(R.string.common_close)).performClick()
            ui.runOnIdle { assertFalse(shown.value) }
            releaseReload.countDown()
            ui.waitUntil(10_000) {
                ui.runOnIdle {
                    val density = second.manager.webView.resources.displayMetrics.density
                    listOf(first, second).all { it.manager.webView.measuredWidth == (820 * density).toInt() && it.manager.webView.measuredHeight == (1180 * density).toInt() }
                }
            }
            assertEquals(820 to 1180, pool.resolvedViewportSize())
        } finally {
            releaseReload.countDown()
            ui.runOnIdle { listOf(first, second).forEach { it.manager.stopLoading() } }
        }
    }

    @Test fun viewportInputBounds() {
        val (pool, _) = mount()
        openPage(R.string.browser_viewport_title)
        selectRadio(1)
        for ((index, pair) in listOf("" to "", "199" to "4100", "200" to "4096", "0" to "0", "abc" to "500", " 400 " to " 600 ", "500" to "600").withIndex()) {
            field(R.string.browser_viewport_width).performScrollTo().performTextReplacement(pair.first)
            field(R.string.browser_viewport_height).performScrollTo().performTextReplacement(pair.second)
            hideKeyboard()
            val apply = ui.onAllNodes(hasText(label(R.string.browser_settings_apply)) and hasClickAction()).onFirst().performScrollTo()
            val enabled = apply.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Disabled) == null
            if (enabled) apply.performClick()
            ui.waitForIdle()
            observe("viewport-input-"+index, viewportState(pool) + mapOf("enabled" to enabled, "inputWidth" to pair.first, "inputHeight" to pair.second))
        }
    }
    private fun seedCookies() {
        val complete = java.util.concurrent.CountDownLatch(2)
        instrumentation.runOnMainSync {
            val history = BrowserHistoryStore.getInstance(ui.activity.applicationContext)
            for (host in listOf("alpha.browser-fixture.invalid", "beta.browser-fixture.invalid")) {
                history.record("https://"+host+"/", "Fixture")
                android.webkit.CookieManager.getInstance().setCookie("https://"+host+"/", "fixture=1; Path=/; Secure") { complete.countDown() }
            }
        }
        assertTrue(complete.await(5, java.util.concurrent.TimeUnit.SECONDS))
    }
    private fun cookies(): Map<String, Any> = ui.runOnIdle {
        listOf("alpha", "beta").associateWith { host -> android.webkit.CookieManager.getInstance().getCookie("https://"+host+".browser-fixture.invalid/") ?: "none" }
    }
    @Test fun filterAndClearDomainCookies() {
        seedCookies()
        mount()
        openPage(R.string.browser_settings_cookies_title)
        ui.onNodeWithText("alpha.browser-fixture.invalid").performScrollTo().assertExists()
        observe("cookies-seeded", cookies())
        field(R.string.browser_settings_filter_by_domain).performScrollTo().performTextReplacement("ALPHA")
        hideKeyboard()
        ui.onNodeWithText("alpha.browser-fixture.invalid").assertExists()
        ui.onNodeWithText("beta.browser-fixture.invalid").assertDoesNotExist()
        field(R.string.browser_settings_filter_by_domain).performTextReplacement("missing")
        hideKeyboard()
        ui.onNodeWithText(ui.activity.getString(R.string.browser_settings_no_domains_match, "missing")).assertExists()
        field(R.string.browser_settings_filter_by_domain).performTextReplacement("")
        hideKeyboard()
        settledClick(ui.onNodeWithContentDescription(ui.activity.getString(R.string.browser_settings_clear_cookies_for,"alpha.browser-fixture.invalid")))
        Thread.sleep(500)
        observe("cookies-one-cleared", cookies())
        ui.onNodeWithText("beta.browser-fixture.invalid").assertExists()
        if (cookies()["alpha"] != "none") {
            ui.onNodeWithContentDescription(ui.activity.getString(R.string.browser_settings_clear_cookies_for,"alpha.browser-fixture.invalid"))
                .performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick) { assertTrue(it()) }
            Thread.sleep(500)
        }
        observe("cookies-after-accessible-clear", cookies())
        capture("browser-cookie-domain")
    }
    @Test fun domainDeletionHandlesCookieVariantsWithoutSigningOutOtherHosts() {
        org.junit.Assume.assumeTrue("Regression for the explicit host-cookie correction",
            InstrumentationRegistry.getArguments().getString("browserSettingsFixHostCookies") == "true")
        seedCookies()
        val ready = java.util.concurrent.CountDownLatch(3)
        val accepted = java.util.concurrent.atomic.AtomicBoolean(true)
        instrumentation.runOnMainSync {
            val cookies = android.webkit.CookieManager.getInstance()
            for (cookie in listOf("domainFixture=1; Domain=alpha.browser-fixture.invalid; Path=/; Secure",
                "httpOnlyFixture=1; Path=/; Secure; HttpOnly", "plainFixture=1; Path=/")) {
                cookies.setCookie("https://alpha.browser-fixture.invalid/", cookie) { success ->
                    if (!success) accepted.set(false)
                    ready.countDown()
                }
            }
        }
        assertTrue(ready.await(5, java.util.concurrent.TimeUnit.SECONDS))
        assertTrue("Native cookie setup must succeed before testing deletion", accepted.get())
        mount()
        openPage(R.string.browser_settings_cookies_title)
        val before = cookies()["alpha"].toString()
        listOf("fixture=1", "domainFixture=1", "httpOnlyFixture=1", "plainFixture=1").forEach { assertTrue(before.contains(it)) }
        settledClick(ui.onNodeWithContentDescription(ui.activity.getString(R.string.browser_settings_clear_cookies_for, "alpha.browser-fixture.invalid")))
        ui.waitUntil(5_000) { cookies()["alpha"] == "none" }
        assertEquals("fixture=1", cookies()["beta"])
        ui.onNodeWithText("alpha.browser-fixture.invalid").assertDoesNotExist()
        ui.onNodeWithText("beta.browser-fixture.invalid").assertExists()
    }

    @Test fun cookiesWithoutHistoryRemainClearable() {
        val ready = java.util.concurrent.CountDownLatch(1)
        instrumentation.runOnMainSync {
            android.webkit.CookieManager.getInstance().setCookie("https://alpha.browser-fixture.invalid/", "fixture=1; Path=/; Secure") { ready.countDown() }
        }
        assertTrue(ready.await(5, java.util.concurrent.TimeUnit.SECONDS))
        mount()
        openPage(R.string.browser_settings_cookies_title)
        ui.onNodeWithText(label(R.string.browser_settings_cookies_stored)).assertExists()
    }

    @Test fun clearAllCookiesRequiresConfirmation() {
        seedCookies()
        mount()
        openPage(R.string.browser_settings_cookies_title)
        settledClick(ui.onNode(hasText(label(R.string.browser_settings_clear_all_cookies)) and hasClickAction()))
        ui.waitUntil(5_000) { ui.onAllNodesWithText(label(R.string.browser_settings_clear_all_dialog_title)).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText(label(R.string.browser_settings_clear_all_dialog_title)).assertExists()
        ui.onNodeWithText(label(R.string.cancel)).performClick()
        observe("cookies-clear-cancelled", cookies())
        settledClick(ui.onNode(hasText(label(R.string.browser_settings_clear_all_cookies)) and hasClickAction()))
        ui.waitUntil(5_000) { ui.onAllNodesWithText(label(R.string.browser_settings_clear_all_dialog_title)).fetchSemanticsNodes().isNotEmpty() }
        capture("browser-clear-confirmation")
        ui.onNodeWithText(label(R.string.browser_settings_clear)).performClick()
        ui.waitUntil(5_000) { cookies().values.all { it == "none" } }
        observe("cookies-all-cleared", cookies())
    }



    @Test fun clearingWebsiteDataRemovesNativeDomStorage() {
        var web: android.webkit.WebView? = null
        fun open() {
            val ready = java.util.concurrent.CountDownLatch(1)
            instrumentation.runOnMainSync {
                web?.destroy()
                web = android.webkit.WebView(ui.activity).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    webViewClient = object : android.webkit.WebViewClient() {
                        override fun onPageFinished(view: android.webkit.WebView?, url: String?) { ready.countDown() }
                    }
                    loadDataWithBaseURL("https://storage.browser-fixture.invalid/", "<html><body>Fixture</body></html>", "text/html", "UTF-8", null)
                }
            }
            assertTrue(ready.await(10, java.util.concurrent.TimeUnit.SECONDS))
        }
        fun evaluate(script: String): String {
            val ready = java.util.concurrent.CountDownLatch(1)
            val result = java.util.concurrent.atomic.AtomicReference<String>()
            instrumentation.runOnMainSync { web!!.evaluateJavascript(script) { result.set(it); ready.countDown() } }
            assertTrue(ready.await(5, java.util.concurrent.TimeUnit.SECONDS))
            return result.get()
        }
        try {
            open()
            evaluate("localStorage.setItem('senko-fixture', 'saved')")
            val before = evaluate("localStorage.getItem('senko-fixture')")
            assertEquals("\"saved\"", before)
            instrumentation.runOnMainSync { clearBrowserSiteData() }
            open()
            var after = evaluate("localStorage.getItem('senko-fixture')")
            for (attempt in 0 until 50) {
                if (after == "null") break
                Thread.sleep(50)
                after = evaluate("localStorage.getItem('senko-fixture')")
            }
            observe("dom-storage", mapOf("before" to before, "after" to after))
        } finally { instrumentation.runOnMainSync { web?.destroy() } }
    }

    private fun detailedStyles() {
        ui.onAllNodes(hasText("" , substring = true), useUnmergedTree = true).fetchSemanticsNodes().forEach { node ->
            val text = node.config.getOrNull(SemanticsProperties.Text).orEmpty().joinToString("|") { it.text }
            val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            node.config.getOrNull(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts)
            layouts.firstOrNull()?.let { layout ->
                val scale = ui.activity.resources.displayMetrics.density
                android.util.Log.i("SenkoBrowserSettingsTree", JSONObject(mapOf("text" to text,
                    "left" to node.boundsInRoot.left / scale, "top" to node.boundsInRoot.top / scale,
                    "width" to node.boundsInRoot.width / scale, "height" to node.boundsInRoot.height / scale,
                    // A Style type token leaves its line height unspecified (NaN), which JSON cannot hold: log it as text.
                    "font" to layout.layoutInput.style.fontSize.value, "line" to layout.layoutInput.style.lineHeight.toString(),
                    "color" to layout.layoutInput.style.color.toString(), "family" to layout.layoutInput.style.fontFamily.toString(),
                    "spacing" to layout.layoutInput.style.letterSpacing.toString())).toString())
            }
        }
    }

    @Test fun initialSheetAndDismissal() {
        val (pool, shown) = mount()
        for (title in listOf(R.string.browser_settings_user_agent, R.string.browser_viewport_title,
            R.string.browser_settings_idle_timeout, R.string.browser_settings_cookies_title)) {
            ui.onNode(hasText(label(title)) and hasClickAction()).assertIsDisplayed()
        }
        ui.onAllNodes(hasSetTextAction()).assertCountEquals(0)
        assertEquals(0, pool.customViewportWidth.value)
        assertEquals(0, pool.customViewportHeight.value)
        capture("browser-initial")
        openPage(R.string.browser_settings_user_agent)
        selectRadio(1)
        ui.onNodeWithContentDescription(label(R.string.back)).performClick()
        ui.onNodeWithText(label(R.string.browser_settings_ua_desktop_chrome)).assertExists()
        ui.onNodeWithContentDescription(label(R.string.common_close)).performClick()
        ui.waitUntil(5_000) { !shown.value }
    }
}
