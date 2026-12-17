package com.usesenko.app.webapp

import com.usesenko.app.ui.preview.RecordProfiles
import android.content.Intent
import android.net.Uri
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class WebAppActivityTest {
    @get:Rule val ui = createEmptyComposeRule()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private fun label(id: Int) = context.getString(id)
    private data class Geometry(val density: Float)
    private fun observe(name: String, fields: Map<String, Any>, geometry: Geometry? = null) {
        val actual = JSONObject(fields)
        android.util.Log.i("SenkoWebAppCheck", "$name|$actual")
        if (InstrumentationRegistry.getArguments().getString("webAppRecord") == "true") return
        val expected = instrumentation.context.assets.open("web-app-activity.json").bufferedReader().use { JSONObject(it.readText()).getJSONObject(name) }
        // With no isolated profiles, the saved app must block every off-origin main-frame request.
        if (name == "navigation" && !RecordProfiles.support().usable) {
            for (scheme in listOf("about", "custom", "data", "file", "http", "https", "mailto")) {
                expected.put("$scheme-intercepted", true)
                expected.put("$scheme-status", 404)
                expected.put("$scheme-mime", "text/plain")
            }
        }
        assertEquals(name, expected.keys().asSequence().toSet(), actual.keys().asSequence().toSet())
        expected.keys().forEach { key ->
            if (key == "closeBounds") {
                val device = requireNotNull(geometry)
                val before = expected.getString(key).split(',').map(String::toFloat)
                val after = actual.getString(key).split(',').map(String::toFloat)
                // Original capture: 1080px wide at 420dpi. Compare logical offsets
                // from the leading edge/status inset, not the current device's raw pixels.
                val baselineDensity = 420f / 160f
                val normalizedBefore = listOf(before[0] / baselineDensity,
                    (before[1] - expected.getInt("statusInset")) / baselineDensity,
                    before[2] / baselineDensity, before[3] / baselineDensity)
                val normalizedAfter = listOf(after[0] / device.density,
                    (after[1] - actual.getInt("statusInset")) / device.density,
                    after[2] / device.density, after[3] / device.density)
                val rounding = maxOf(1f / baselineDensity, 1f / device.density) + 0.01f
                normalizedBefore.zip(normalizedAfter).forEach { (a, b) -> assertEquals("$name.$key logical geometry", a, b, rounding) }
            } else if (key == "statusInset") {
                assertTrue("Visible status bars contribute an inset", actual.getInt(key) > 0)
            } else assertEquals("$name.$key", expected.get(key), actual.get(key))
        }
    }
    private fun views(view: View): List<View> = listOf(view) + if (view is ViewGroup) (0 until view.childCount).flatMap { views(view.getChildAt(it)) } else emptyList()
    private fun js(web: WebView, script: String): String {
        val complete = CountDownLatch(1)
        var value = ""
        instrumentation.runOnMainSync { web.evaluateJavascript(script) { value = it; complete.countDown() } }
        assertTrue("JavaScript callback for $script", complete.await(10, TimeUnit.SECONDS))
        return value
    }
    private fun script(web: WebView, expression: String, value: String) {
        ui.waitUntil(15_000) { js(web, expression) == value }
    }
    private fun reveal(web: WebView) {
        instrumentation.runOnMainSync {
            val now = android.os.SystemClock.uptimeMillis()
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val event = MotionEvent.obtain(now, now + 20, action, 8f, 8f, 0)
                web.dispatchTouchEvent(event); event.recycle()
            }
        }
        ui.waitForIdle()
    }
    private fun click(id: Int, web: WebView) {
        reveal(web)
        ui.onNodeWithContentDescription(label(R.string.webpreview_more)).performClick()
        ui.onNodeWithText(label(id)).performClick()
    }
    private fun labels(): String = ui.onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes()
        .flatMap { root -> sequenceOf(root).plus(descendants(root)).toList() }
        .flatMap { node -> node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } }
        .distinct().sorted().joinToString("|")
    private fun descendants(node: androidx.compose.ui.semantics.SemanticsNode): Sequence<androidx.compose.ui.semantics.SemanticsNode> = node.children.asSequence().flatMap { sequenceOf(it) + descendants(it) }

    private fun capture(name: String) {
        if (InstrumentationRegistry.getArguments().getString("webAppCapture") != "true") return
        ui.waitForIdle(); Thread.sleep(300)
        val captureName = InstrumentationRegistry.getArguments().getString("webAppCapturePrefix").orEmpty() + name
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        bitmap.recycle()
        val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
        chunks.forEachIndexed { index, data -> android.util.Log.i("SenkoWebPreviewPNG", "$captureName|$index|$data") }
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "$captureName|END|${chunks.size}|$hash")
    }
    private fun fixture(missing: Boolean = false, action: (ActivityScenario<WebAppActivity>, WebView?, File) -> Unit) {
        val session = "web-app-fixture-${UUID.randomUUID()}"
        val directory = File(context.filesDir, "senko-sessions/$session/workspace").apply { mkdirs() }
        val pageName = "fixture-${UUID.randomUUID()} + #.html"
        File(directory, pageName).writeText("<html><title>Saved fixture</title><meta name='viewport' content='width=device-width'><body style='margin:24px;font:20px sans-serif;background:white;color:#111'><h1>Saved local app</h1><button id='play'>Play</button><script src='sibling.js'></script></body></html>")
        File(directory, "sibling.js").writeText("window.fixtureToken='original';document.getElementById('play').onclick=()=>window.played=true;")
        val app = context.applicationContext as SenkoApp
        val shortcut = runBlocking { app.webAppShortcutRepository.create(
            htmlPath = "/var/senko/workspace/" + if (missing) "missing.html" else pageName,
            pathScope = "session_attachment", scopeContext = session, title = "Saved fixture",
            iconRef = "preset:game", iconCachePath = null, sourceSessionId = session,
        ) }
        var cookies = true
        instrumentation.runOnMainSync { cookies = CookieManager.getInstance().acceptCookie() }
        val intent = Intent(context, WebAppActivity::class.java).setAction(WebAppActivity.ACTION_OPEN_WEBAPP)
            .putExtra(WebAppActivity.EXTRA_SHORTCUT_ID, shortcut.id)
        val scenario = ActivityScenario.launch<WebAppActivity>(intent)
        try {
            var web: WebView? = null
            if (!missing) {
                ui.waitUntil(15_000) { scenario.onActivity { web = views(it.window.decorView).filterIsInstance<WebView>().firstOrNull() }; web != null }
                script(requireNotNull(web), "window.fixtureToken", "\"original\"")
            } else ui.onNodeWithText(label(R.string.webapp_source_missing_title)).assertIsDisplayed()
            // A saved app may only set its own third-party cookie preference.
            instrumentation.runOnMainSync { assertEquals(cookies, CookieManager.getInstance().acceptCookie()) }
            action(scenario, web, directory)
        } finally {
            scenario.close()
            instrumentation.runOnMainSync { CookieManager.getInstance().setAcceptCookie(cookies) }
            runBlocking { app.webAppShortcutRepository.delete(shortcut.id) }
            directory.parentFile?.deleteRecursively()
        }
    }

    @Suppress("DEPRECATION")
    @Test fun savedAppConfigurationAndChrome() = fixture { scenario, supplied, _ ->
        val web = requireNotNull(supplied)
        reveal(web)
        val visible = labels()
        val closeBounds = ui.onNodeWithContentDescription(label(R.string.webapp_action_close)).fetchSemanticsNode().boundsInRoot
        val moreBounds = ui.onNodeWithContentDescription(label(R.string.webpreview_more)).fetchSemanticsNode().boundsInRoot
        assertEquals(closeBounds.width, moreBounds.width, 1f)
        assertEquals(closeBounds.height, moreBounds.height, 1f)
        assertEquals(closeBounds.top, moreBounds.top, 1f)
        assertEquals(closeBounds.left, web.width - moreBounds.right, 1f)
        val location = js(web, "location.origin")
        val viewport = js(web, "innerWidth > 0 && innerHeight > 0")
        scenario.onActivity { activity ->
            val s = web.settings
            val insets = ViewCompat.getRootWindowInsets(web)
            observe("configuration", linkedMapOf(
                "javascript" to s.javaScriptEnabled, "storage" to s.domStorageEnabled, "database" to s.databaseEnabled,
                "fileAccess" to s.allowFileAccess, "contentAccess" to s.allowContentAccess,
                "fileUrlAccess" to s.allowFileAccessFromFileURLs, "universalFileAccess" to s.allowUniversalAccessFromFileURLs,
                "mixedContent" to s.mixedContentMode, "cache" to s.cacheMode,
                "wideViewport" to s.useWideViewPort, "overview" to s.loadWithOverviewMode,
                "zoom" to s.supportZoom(), "zoomControls" to s.builtInZoomControls, "displayZoomControls" to s.displayZoomControls,
                "mediaGesture" to s.mediaPlaybackRequiresUserGesture, "textZoom" to s.textZoom,
                "multipleWindows" to s.supportMultipleWindows(), "javascriptWindows" to s.javaScriptCanOpenWindowsAutomatically,
                "thirdPartyCookies" to CookieManager.getInstance().acceptThirdPartyCookies(web),
                "defaultAgent" to (s.userAgentString == WebSettings.getDefaultUserAgent(activity)),
                "origin" to location, "viewport" to viewport, "labels" to visible,
                "statusVisible" to (insets?.isVisible(WindowInsetsCompat.Type.statusBars()) ?: false),
                "navigationVisible" to (insets?.isVisible(WindowInsetsCompat.Type.navigationBars()) ?: false),
                "statusInset" to (insets?.getInsets(WindowInsetsCompat.Type.statusBars())?.top ?: 0),
                "webTop" to IntArray(2).also { web.getLocationOnScreen(it) }[1],
                "closeBounds" to "${closeBounds.left},${closeBounds.top},${closeBounds.width},${closeBounds.height}",
                "lightStatus" to androidx.core.view.WindowCompat.getInsetsController(activity.window, activity.window.decorView).isAppearanceLightStatusBars,
                "lightNavigation" to androidx.core.view.WindowCompat.getInsetsController(activity.window, activity.window.decorView).isAppearanceLightNavigationBars,
            ), Geometry(activity.resources.displayMetrics.density))
        }
        capture("webapp-initial")
        reveal(web)
        ui.onNodeWithContentDescription(label(R.string.webpreview_more)).performClick()
        ui.mainClock.advanceTimeBy(4_500)
        for (id in listOf(R.string.webapp_action_reload, R.string.webapp_action_fullscreen,
            R.string.webapp_action_share, R.string.webapp_action_open_browser)) {
            ui.onNodeWithText(label(id)).assertIsDisplayed()
        }
        ui.onNodeWithText(label(R.string.webapp_action_fullscreen)).performClick()
        observe("toggledChrome", mapOf("labels" to labels(), "samePage" to js(web,"window.fixtureToken")))
        capture("webapp-toggled")
    }

    @Test fun reloadAndNavigationPolicy() = fixture { scenario, supplied, directory ->
        val web = requireNotNull(supplied)
        val originalUrl = js(web, "location.href").trim('"').replace("\\u0026", "&")
        val root = Uri.parse(originalUrl).buildUpon().path(Uri.parse(originalUrl).path!!.substringBeforeLast('/') + "/").build()
        File(directory.parentFile, "outside.html").writeText("OUTSIDE_FIXTURE")
        val routes = linkedMapOf(
            "entry" to Uri.parse(originalUrl),
            "traversal" to Uri.parse("https://appassets.androidplatform.net/%2e%2e/outside.html"),
            "sibling" to root.buildUpon().appendPath("sibling.html").build(),
            "https" to Uri.parse("https://example.invalid/"), "http" to Uri.parse("http://example.invalid/"),
            "mailto" to Uri.parse("mailto:fixture@example.invalid"), "custom" to Uri.parse("fixture-unhandled://example"),
            "about" to Uri.parse("about:blank"), "data" to Uri.parse("data:text/html,fixture"),
            "file" to Uri.fromFile(File(directory, "page + #.html")),
        )
        val policies = linkedMapOf<String, Any>()
        // A tapped web link now opens the browser; held back here so the page under test stays in front.
        val browser = IntentCapture()
        instrumentation.addMonitor(browser)
        scenario.onActivity {
            for ((name, destination) in routes) {
                val request = object : WebResourceRequest {
                    override fun getUrl() = destination
                    override fun isForMainFrame() = true
                    override fun isRedirect() = false
                    override fun hasGesture() = true
                    override fun getMethod() = "GET"
                    override fun getRequestHeaders() = emptyMap<String, String>()
                }
                policies[name] = web.webViewClient.shouldOverrideUrlLoading(web, request)
                val response = web.webViewClient.shouldInterceptRequest(web, request)
                policies[name + "-status"] = response?.statusCode ?: 0
                policies[name + "-intercepted"] = response != null
                policies[name + "-mime"] = response?.mimeType ?: "nil"
                val content = response?.data?.bufferedReader()?.use { input -> input.readText() }
                policies[name + "-outsideLeak"] = content?.contains("OUTSIDE_FIXTURE") == true
            }
        }
        instrumentation.removeMonitor(browser)
        assertEquals(listOf("https://example.invalid/", "http://example.invalid/"), browser.intents.map { it.dataString })
        observe("navigation", policies)
        js(web, "localStorage.setItem('fixture-reload','kept');window.fixtureToken='changed'")
        click(R.string.webapp_action_reload, web)
        script(web, "window.fixtureToken", "\"original\"")
        observe("reload", mapOf("token" to js(web,"window.fixtureToken"), "storage" to js(web,"localStorage.getItem('fixture-reload')")))
    }

    private class IntentCapture : android.app.Instrumentation.ActivityMonitor() {
        val intents = java.util.concurrent.CopyOnWriteArrayList<Intent>()
        override fun onStartActivity(intent: Intent): android.app.Instrumentation.ActivityResult? {
            intents.add(Intent(intent))
            return android.app.Instrumentation.ActivityResult(android.app.Activity.RESULT_CANCELED, null)
        }
    }
    @Suppress("DEPRECATION")
    @Test fun nativeSharingAndBrowserActions() = fixture { _, supplied, directory ->
        val web = requireNotNull(supplied)
        val monitor = IntentCapture()
        instrumentation.addMonitor(monitor)
        try {
            for ((name, id) in listOf("share" to R.string.webapp_action_share, "browser" to R.string.webapp_action_open_browser)) {
                monitor.intents.clear()
                click(id, web)
                ui.waitUntil(10_000) { monitor.intents.isNotEmpty() }
                val outer = monitor.intents.last()
                val inner = if (outer.action == Intent.ACTION_CHOOSER) requireNotNull(outer.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)) else outer
                val stream = inner.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                val uri = stream ?: inner.data
                val bytes = uri?.let { context.contentResolver.openInputStream(it)?.use { input -> input.readBytes() } }
                val page = directory.listFiles()!!.first { it.extension == "html" }.readBytes()
                observe(name, mapOf(
                    "outerAction" to (outer.action ?: "nil"), "action" to (inner.action ?: "nil"),
                    "type" to (inner.type ?: "nil"), "scheme" to (uri?.scheme ?: "nil"),
                    "authority" to (uri?.authority ?: "nil"), "readGrant" to (inner.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0),
                    "hasStream" to (stream != null), "sameFile" to (bytes?.contentEquals(page) == true),
                    "clipData" to (inner.clipData != null),
                ))
            }
        } finally { instrumentation.removeMonitor(monitor) }
    }

    @Test fun missingSourceOpensItsOwningSession() = fixture(missing = true) { scenario, _, _ ->
        val monitor = IntentCapture()
        instrumentation.addMonitor(monitor)
        try {
            lateinit var activity: WebAppActivity
            scenario.onActivity { activity = it }
            ui.onNodeWithText(label(R.string.webapp_open_in_senko)).performClick()
            ui.waitUntil(10_000) { monitor.intents.isNotEmpty() }
            val intent = monitor.intents.last()
            var finishing = false
            instrumentation.runOnMainSync { finishing = activity.isFinishing }
            observe("openOwner", mapOf(
                "component" to (intent.component?.className ?: "nil"), "action" to (intent.action ?: "nil"),
                "targetSession" to (intent.data?.toString()?.startsWith("senko://session/web-app-fixture-") == true),
                "flags" to intent.flags, "finishing" to finishing,
            ))
        } finally { instrumentation.removeMonitor(monitor) }
    }

    @Test fun toolbarSettlesAndReturnsAfterTouch() = fixture { scenario, supplied, _ ->
        val web = requireNotNull(supplied)
        reveal(web)
        ui.mainClock.advanceTimeBy(4_500)
        ui.waitForIdle()
        ui.onNodeWithContentDescription(label(R.string.webapp_action_close)).assertDoesNotExist()
        reveal(web)
        ui.onNodeWithContentDescription(label(R.string.webapp_action_close)).assertIsDisplayed()
        capture("webapp-controls-returned")
        click(R.string.webapp_action_fullscreen, web)
        Thread.sleep(500)
        val fullscreenLabels = labels()
        val fields = linkedMapOf<String, Any>("labels" to fullscreenLabels)
        scenario.onActivity {
            val insets = ViewCompat.getRootWindowInsets(web)
            fields["status"] = insets?.isVisible(WindowInsetsCompat.Type.statusBars()) ?: false
            fields["navigation"] = insets?.isVisible(WindowInsetsCompat.Type.navigationBars()) ?: false
        }
        observe("fullscreenInsets", fields)
        ui.mainClock.advanceTimeBy(4_500)
        ui.waitForIdle()
        ui.onNodeWithContentDescription(label(R.string.webapp_action_close)).assertDoesNotExist()
        reveal(web)
        ui.onNodeWithContentDescription(label(R.string.webapp_action_close)).assertIsDisplayed()
        val point = org.json.JSONArray(org.json.JSONTokener(js(web, "JSON.stringify((()=>{const r=document.getElementById('play').getBoundingClientRect();return [(r.x+r.width/2)*devicePixelRatio,(r.y+r.height/2)*devicePixelRatio]})())")).nextValue().toString())
        instrumentation.runOnMainSync {
            val now = android.os.SystemClock.uptimeMillis()
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val event = MotionEvent.obtain(now, now + 30, action, point.getDouble(0).toFloat(), point.getDouble(1).toFloat(), 0)
                web.dispatchTouchEvent(event); event.recycle()
            }
        }
        script(web, "window.played", "true")
        lateinit var activity: WebAppActivity
        scenario.onActivity { activity = it }
        androidx.test.espresso.Espresso.pressBackUnconditionally()
        var finishing = true
        instrumentation.runOnMainSync { finishing = activity.isFinishing }
        Thread.sleep(350)
        ui.waitForIdle()
        val back = linkedMapOf<String, Any>("finishing" to finishing, "labels" to if (finishing) "closed" else labels())
        instrumentation.runOnMainSync {
            val insets = ViewCompat.getRootWindowInsets(web)
            back["status"] = insets?.isVisible(WindowInsetsCompat.Type.statusBars()) ?: false
            back["navigation"] = insets?.isVisible(WindowInsetsCompat.Type.navigationBars()) ?: false
        }
        observe("fullscreenBack", back)
        reveal(web)
        ui.onNodeWithContentDescription(label(R.string.webpreview_more)).performClick()
        ui.onNodeWithText(label(R.string.webapp_action_fullscreen)).assertIsDisplayed()
        androidx.test.espresso.Espresso.pressBack()
        androidx.test.espresso.Espresso.pressBackUnconditionally()
        instrumentation.runOnMainSync { observe("secondBack", mapOf("closed" to (activity.isFinishing || activity.isDestroyed))) }
    }

    @Test fun normalBackClosesTheActivity() = fixture { scenario, _, _ ->
        lateinit var activity: WebAppActivity
        scenario.onActivity { activity = it }
        androidx.test.espresso.Espresso.pressBackUnconditionally()
        var closed = false
        instrumentation.runOnMainSync { closed = activity.isFinishing || activity.isDestroyed }
        observe("normalBack", mapOf("closed" to closed))
    }

    @Test fun absentShortcutIdHasARecoverableState() {
        val scenario = ActivityScenario.launch<WebAppActivity>(Intent(context, WebAppActivity::class.java))
        try {
            ui.waitUntil(10_000) {
                scenario.state == androidx.lifecycle.Lifecycle.State.DESTROYED ||
                    ui.onAllNodesWithText(label(R.string.webapp_source_missing_title)).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()
            }
            val closed = scenario.state == androidx.lifecycle.Lifecycle.State.DESTROYED
            observe("missingId", mapOf("closed" to closed, "labels" to if (closed) "closed" else labels()))
        } finally { scenario.close() }
    }

    @Test fun reusedActivityLoadsAnotherShortcutAndCanReopenTheSameOne() = fixture { scenario, firstWeb, _ ->
        val app = context.applicationContext as SenkoApp
        val session = "web-app-retarget-${UUID.randomUUID()}"
        val folder = File(context.filesDir, "senko-sessions/$session/workspace").apply { mkdirs() }
        File(folder, "second.html").writeText("<html><meta name='viewport' content='width=device-width'><body>Second saved app<script>window.fixtureToken='second'</script></body></html>")
        val shortcut = runBlocking { app.webAppShortcutRepository.create(
            htmlPath = "/var/senko/workspace/second.html", pathScope = "session_attachment", scopeContext = session,
            title = "Second saved app", iconRef = "preset:game", iconCachePath = null, sourceSessionId = session,
        ) }
        try {
            var previous = requireNotNull(firstWeb)
            repeat(2) {
                scenario.onActivity { activity ->
                    instrumentation.callActivityOnNewIntent(activity, Intent(context, WebAppActivity::class.java)
                        .setAction(WebAppActivity.ACTION_OPEN_WEBAPP).putExtra(WebAppActivity.EXTRA_SHORTCUT_ID, shortcut.id))
                }
                var current: WebView? = null
                ui.waitUntil(15_000) {
                    scenario.onActivity { activity -> current = views(activity.window.decorView).filterIsInstance<WebView>().firstOrNull() }
                    current != null && current !== previous
                }
                script(requireNotNull(current), "window.fixtureToken", "\"second\"")
                previous = requireNotNull(current)
            }
        } finally {
            runBlocking { app.webAppShortcutRepository.delete(shortcut.id) }
            folder.parentFile?.deleteRecursively()
        }
    }

    @Test fun explicitReloadRefreshesEditedScriptsAndKeepsStorage() = fixture { _, supplied, directory ->
        val web = requireNotNull(supplied)
        js(web, "localStorage.setItem('reload-regression','kept');window.fixtureToken='changed'")
        File(directory, "sibling.js").writeText("window.fixtureToken='updated';")
        click(R.string.webapp_action_reload, web)
        script(web, "window.fixtureToken", "\"updated\"")
        assertEquals("\"kept\"", js(web, "localStorage.getItem('reload-regression')"))
    }

    @Test fun reloadKeepsSiblingAndHistoryLocations() = fixture { _, supplied, directory ->
        val web = requireNotNull(supplied)
        File(directory, "sibling-page.html").writeText("<html><body>Sibling<script>window.fixtureToken='sibling'</script></body></html>")
        instrumentation.runOnMainSync { web.loadUrl("https://appassets.androidplatform.net/sibling-page.html") }
        script(web, "window.fixtureToken", "\"sibling\"")
        for (historyChange in listOf(false, true)) {
            if (historyChange) js(web, "history.pushState({},'', '?route=next#section');'changed'")
            val location = js(web, "location.href")
            js(web, "window.fixtureToken='changed'")
            click(R.string.webapp_action_reload, web)
            script(web, "window.fixtureToken", "\"sibling\"")
            assertEquals(location, js(web, "location.href"))
        }
    }

    @Test fun failedExportsNotifyWithoutOpeningARecipient() = fixture { _, supplied, directory ->
        val web = requireNotNull(supplied)
        directory.listFiles()!!.first { it.extension == "html" }.delete()
        val monitor = IntentCapture()
        instrumentation.addMonitor(monitor)
        try {
            for (id in listOf(R.string.webapp_action_share, R.string.webapp_action_open_browser)) {
                val message = label(R.string.webapp_no_browser_app)
                // The failure is a passing note on the page now (it was a system toast); wait for it to pass between rounds.
                click(id, web)
                ui.waitUntil(10_000) { ui.onAllNodes(androidx.compose.ui.test.hasText(message)).fetchSemanticsNodes().isNotEmpty() }
                // Announced as the toast was: a polite live region.
                ui.onNode(androidx.compose.ui.test.hasTestTag("senko-passing-note") and androidx.compose.ui.test.hasText(message))
                    .assert(androidx.compose.ui.test.SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.LiveRegion,
                        androidx.compose.ui.semantics.LiveRegionMode.Polite))
                ui.waitUntil(10_000) { ui.onAllNodes(androidx.compose.ui.test.hasText(message)).fetchSemanticsNodes().isEmpty() }
                assertTrue(monitor.intents.isEmpty())
            }
        } finally { instrumentation.removeMonitor(monitor) }
    }

    @Suppress("DEPRECATION")
    @Test fun exportsExpireOldCopiesAndKeepRecentRecipientsIntact() = fixture { _, supplied, directory ->
        val web = requireNotNull(supplied)
        val root = File(context.cacheDir, "share/webapps").apply { mkdirs() }
        val expired = File(root, UUID.randomUUID().toString()).apply { mkdirs(); File(this,"old.html").writeText("old") }
        val recent = File(root, UUID.randomUUID().toString()).apply { mkdirs(); File(this,"recent.html").writeText("recent") }
        assertTrue(expired.setLastModified(System.currentTimeMillis() - TimeUnit.HOURS.toMillis(25)))
        val monitor = IntentCapture()
        val created = mutableListOf<File>()
        instrumentation.addMonitor(monitor)
        try {
            fun export(): Uri {
                monitor.intents.clear()
                click(R.string.webapp_action_open_browser, web)
                ui.waitUntil(10_000) { monitor.intents.isNotEmpty() }
                val uri = requireNotNull(monitor.intents.last().data)
                created += File(root, uri.pathSegments[2])
                return uri
            }
            val first = export()
            val original = context.contentResolver.openInputStream(first)!!.use { it.readBytes() }
            assertFalse(expired.exists())
            assertTrue(recent.exists())
            directory.listFiles()!!.first { it.extension == "html" }.appendText("<!-- second export -->")
            val second = export()
            assertNotEquals(first, second)
            assertArrayEquals(original, context.contentResolver.openInputStream(first)!!.use { it.readBytes() })
            assertTrue(context.contentResolver.openInputStream(second)!!.bufferedReader().use { it.readText() }.contains("second export"))
        } finally {
            instrumentation.removeMonitor(monitor)
            expired.deleteRecursively(); recent.deleteRecursively(); created.forEach { it.deleteRecursively() }
        }
    }

    @Test fun missingSourceExplainsRecovery() = fixture(missing = true) { _, _, _ ->
        observe("missingSource", mapOf("labels" to labels()))
        capture("webapp-missing")
    }
}
