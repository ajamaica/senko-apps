package com.usesenko.app.ui.preview

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import android.view.MotionEvent
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.action.ViewActions.replaceText
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.browser.BrowserWebView
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class WebPreviewEngineTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    private fun observe(name: String, values: Map<String, Any>) {
        val actual = JSONObject(values)
        android.util.Log.i("SenkoPreviewEngine", "$name|$actual")
        if (InstrumentationRegistry.getArguments().getString("previewEngineRecord") == "true") return
        val baseline = InstrumentationRegistry.getInstrumentation().context.assets
            .open("web-preview-engine.json").bufferedReader().use { JSONObject(it.readText()) }.getJSONObject(name)
        assertEquals(name, baseline.keys().asSequence().toSet(), actual.keys().asSequence().toSet())
        baseline.keys().forEach { key -> assertEquals("$name.$key", baseline.get(key), actual.get(key)) }
    }

    private fun js(holder: WebViewHolder, script: String): String {
        val done = CountDownLatch(1)
        var value = ""
        ui.runOnIdle { holder.webView.evaluateJavascript(script) { value = it; done.countDown() } }
        assertTrue("JavaScript callback", done.await(10, TimeUnit.SECONDS))
        return value
    }

    private fun waitForScript(holder: WebViewHolder, expression: String, expected: String) {
        try { ui.waitUntil(15_000) { js(holder, expression) == expected } }
        catch (error: androidx.compose.ui.test.ComposeTimeoutException) {
            throw AssertionError("$expression expected $expected, observed ${js(holder, expression)}", error)
        }
    }

    private fun observedWidth(holder: WebViewHolder): String {
        val width = js(holder, "innerWidth")
        var deviceWidth = 0.0
        ui.runOnIdle { deviceWidth = kotlin.math.ceil(holder.webView.width / ui.activity.resources.displayMetrics.density.toDouble()) }
        return if (kotlin.math.abs(width.toDouble() - deviceWidth) <= 2) "device" else width
    }

    private fun fixture(action: (WebViewHolder, File) -> Unit) {
        val directory = File(ui.activity.cacheDir, "preview-engine-${UUID.randomUUID()}").apply { mkdirs() }
        val page = File(directory, "page + #.html").apply {
            writeText("<html><title>Engine fixture</title><meta name='viewport' content='width=device-width'><body><button id='play'>Play</button><script src='sibling.js'></script></body></html>")
        }
        File(directory, "sibling.js").writeText("window.generation='first';window.touches=0;document.addEventListener('touchstart',()=>window.touches++);window.fixtureReady=true;")
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(ui.activity, Uri.fromFile(page).toString()) }
        try { action(holder, directory) }
        finally { ui.runOnIdle { holder.destroy() }; directory.deleteRecursively() }
    }

    @Suppress("DEPRECATION")
    @Test fun configurationAndDeferredLoading() = fixture { holder, _ ->
        ui.runOnIdle {
            val settings = holder.webView.settings
            observe("configuration", linkedMapOf(
                "javascript" to settings.javaScriptEnabled, "domStorage" to settings.domStorageEnabled,
                "database" to settings.databaseEnabled, "cache" to settings.cacheMode,
                "fileAccess" to settings.allowFileAccess, "contentAccess" to settings.allowContentAccess,
                "fileUrlAccess" to settings.allowFileAccessFromFileURLs,
                "universalFileAccess" to settings.allowUniversalAccessFromFileURLs,
                "mixedContent" to settings.mixedContentMode, "wideViewport" to settings.useWideViewPort,
                "overview" to settings.loadWithOverviewMode, "zoom" to settings.supportZoom(),
                "zoomControls" to settings.builtInZoomControls, "displayZoomControls" to settings.displayZoomControls,
                "mediaGesture" to settings.mediaPlaybackRequiresUserGesture, "textZoom" to settings.textZoom,
                "multipleWindows" to settings.supportMultipleWindows(), "javascriptWindows" to settings.javaScriptCanOpenWindowsAutomatically,
                // A local page is the guest's: third-party cookies off, read from the profile the page runs in
                // (its chat's where the WebView has profiles, else the default one).
                "thirdPartyCookies" to (if (androidx.webkit.WebViewFeature.isFeatureSupported(androidx.webkit.WebViewFeature.MULTI_PROFILE))
                    androidx.webkit.WebViewCompat.getProfile(holder.webView).cookieManager else CookieManager.getInstance()).acceptThirdPartyCookies(holder.webView),
                "defaultAgent" to (settings.userAgentString == WebSettings.getDefaultUserAgent(ui.activity)),
                "initialTitle" to holder.pageTitle, "initialLoading" to holder.isLoading,
                "initialDesktop" to holder.desktopMode, "initialUrl" to holder.currentUrl.startsWith("file:"),
                "unloaded" to (holder.webView.url == null),
            ))
            holder.startIfNeeded()
        }
        Thread.sleep(200)
        ui.runOnIdle { assertNull("Do not load an unattached WebView", holder.webView.url) }
        ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
        waitForScript(holder, "window.fixtureReady", "true")
        ui.waitUntil(10_000) { holder.pageTitle == "Engine fixture" && !holder.isLoading }
        assertEquals("true", js(holder, "innerWidth>0&&innerHeight>0"))
        assertEquals("\"kept\"", js(holder, "window.singleLoadToken='kept'"))
        ui.runOnIdle { holder.startIfNeeded() }
        assertEquals("\"kept\"", js(holder, "window.singleLoadToken"))
    }

    @Test fun desktopModeAndPageCallbacks() = fixture { holder, _ ->
        ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
        ui.runOnIdle { holder.startIfNeeded() }
        waitForScript(holder, "window.fixtureReady", "true")
        var originalAgent = ""
        ui.runOnIdle { originalAgent = holder.webView.settings.userAgentString }
        js(holder, "window.modeMarker='old'")
        ui.runOnIdle { holder.toggleDesktopMode() }
        waitForScript(holder, "window.modeMarker===undefined&&window.fixtureReady===true", "true")
        ui.waitUntil(10_000) { !holder.isLoading }
        val desktopViewport = js(holder, "document.querySelector('meta[name=viewport]')?.content")
        val desktopWidth = observedWidth(holder)
        val desktopStyles = js(holder, "JSON.stringify({root:document.documentElement.style.cssText,body:document.body.style.cssText})")
        ui.runOnIdle { observe("desktop", mapOf(
            "enabled" to holder.desktopMode,
            "agentChanged" to (holder.webView.settings.userAgentString != originalAgent),
            "agentHasMobile" to holder.webView.settings.userAgentString.contains("Mobile"),
            "agentHasAndroid" to holder.webView.settings.userAgentString.contains("Android"),
            "wideViewport" to holder.webView.settings.useWideViewPort,
            "overview" to holder.webView.settings.loadWithOverviewMode,
            "viewport" to desktopViewport, "cssWidth" to desktopWidth,
            "styles" to desktopStyles,
        ))
            assertTrue("Desktop pinch zoom", holder.webView.settings.builtInZoomControls)
            assertFalse("No floating zoom controls", holder.webView.settings.displayZoomControls)
        }
        js(holder, "window.modeMarker='old'")
        ui.runOnIdle { holder.toggleDesktopMode() }
        waitForScript(holder, "window.modeMarker===undefined&&window.fixtureReady===true", "true")
        ui.waitUntil(10_000) { !holder.isLoading }
        val mobileViewport = js(holder, "document.querySelector('meta[name=viewport]')?.content")
        val mobileStyles = js(holder, "JSON.stringify({root:document.documentElement.style.cssText,body:document.body.style.cssText})")
        ui.runOnIdle {
            holder.webView.webChromeClient!!.onReceivedTitle(holder.webView, "Updated title")
            val updated = holder.pageTitle
            holder.webView.webChromeClient!!.onReceivedTitle(holder.webView, "")
            observe("mobileAndTitle", mapOf(
                "disabled" to !holder.desktopMode,
                "agentRestored" to (originalAgent == holder.webView.settings.userAgentString),
                "wideViewport" to holder.webView.settings.useWideViewPort,
                "overview" to holder.webView.settings.loadWithOverviewMode,
                "updatedTitle" to updated, "emptyTitle" to holder.pageTitle,
                "viewport" to mobileViewport,
                "styles" to mobileStyles,
            ))
            assertTrue(holder.webView.settings.builtInZoomControls)
            assertFalse(holder.webView.settings.displayZoomControls)
        }
    }

    @Test fun javascriptDialogsReturnTheSelectedValues() = fixture { holder, _ ->
        ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
        ui.runOnIdle { holder.startIfNeeded() }
        waitForScript(holder, "window.fixtureReady", "true")
        fun waitForDialog(message: String) {
            ui.waitUntil(10_000) {
                try { onView(withText(message)).inRoot(isDialog()).check(matches(isDisplayed())); true }
                catch (_: androidx.test.espresso.NoMatchingViewException) { false }
                catch (_: androidx.test.espresso.NoMatchingRootException) { false }
            }
        }
        fun begin(message: String, script: String) {
            ui.runOnIdle { holder.webView.evaluateJavascript(script, null) }
            waitForDialog(message)
        }
        fun choose(positive: Boolean) { onView(withId(if (positive) android.R.id.button1 else android.R.id.button2)).inRoot(isDialog()).perform(click()) }
        begin("Fixture confirm", "window.dialogValue='waiting';window.dialogValue=String(confirm('Fixture confirm'))")
        choose(false)
        waitForScript(holder, "window.dialogValue", "\"false\"")
        begin("Fixture accept", "window.dialogValue='waiting';window.dialogValue=String(confirm('Fixture accept'))")
        choose(true)
        waitForScript(holder, "window.dialogValue", "\"true\"")
        begin("Fixture prompt", "window.dialogValue='waiting';window.dialogValue=prompt('Fixture prompt','seed')")
        onView(isAssignableFrom(android.widget.EditText::class.java)).inRoot(isDialog()).perform(replaceText("chosen"))
        choose(true)
        waitForScript(holder, "window.dialogValue", "\"chosen\"")
        begin("Fixture alert", "window.dialogValue='waiting';alert('Fixture alert');window.dialogValue='done'")
        choose(true)
        waitForScript(holder, "window.dialogValue", "\"done\"")
        begin("Chained first", "window.dialogValue='waiting';window.dialogValue=String(confirm('Chained first'))+':'+String(confirm('Chained second'))")
        choose(true)
        waitForDialog("Chained second")
        choose(false)
        waitForScript(holder, "window.dialogValue", "\"true:false\"")
    }

    /** The chat builds its preview on the application context; the dialog must still find the screen showing it. */
    @Test fun dialogsShowWhenThePreviewIsBuiltOnTheApplicationContext() {
        val directory = File(ui.activity.cacheDir, "preview-engine-${UUID.randomUUID()}").apply { mkdirs() }
        val page = File(directory, "page.html").apply { writeText("<html><body><script>window.fixtureReady=true</script></body></html>") }
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(ui.activity.applicationContext, Uri.fromFile(page).toString()) }
        try {
            ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
            ui.runOnIdle { holder.startIfNeeded() }
            waitForScript(holder, "window.fixtureReady", "true")
            ui.runOnIdle { holder.webView.evaluateJavascript("window.dialogValue='waiting';window.dialogValue=String(confirm('App context confirm'))", null) }
            ui.waitUntil(10_000) {
                try { onView(withText("App context confirm")).inRoot(isDialog()).check(matches(isDisplayed())); true }
                catch (_: androidx.test.espresso.NoMatchingViewException) { false }
                catch (_: androidx.test.espresso.NoMatchingRootException) { false }
            }
            onView(withId(android.R.id.button1)).inRoot(isDialog()).perform(click())
            waitForScript(holder, "window.dialogValue", "\"true\"")
        } finally { ui.runOnIdle { holder.destroy() }; directory.deleteRecursively() }
    }

    @Test fun localPageLoadsItsChatFilesBySenkoAddress() {
        val session = "preview-engine-" + UUID.randomUUID().toString().replace("-", "")
        val sessionRoot = File(ui.activity.filesDir, "senko-sessions/$session")
        val workspace = File(sessionRoot, "workspace/app").apply { mkdirs() }
        File(sessionRoot, "attachments").mkdirs()
        File(sessionRoot, "attachments/extra.js").writeText("window.fromAttachments='served'")
        File(sessionRoot, "offloads").mkdirs()
        File(sessionRoot, "offloads/private.js").writeText("window.fromOffloads='served'")
        // A link inside a served folder must not reach a file outside it.
        java.nio.file.Files.createSymbolicLink(File(sessionRoot, "attachments/link.js").toPath(), File(sessionRoot, "offloads/private.js").toPath())
        val page = File(workspace, "index.html").apply {
            writeText("<html><body><script src='senko://attachments/extra.js'></script>" +
                "<script src='senko://offloads/private.js' onerror=\"window.offloads='refused'\"></script>" +
                "<script src='senko://attachments/link.js' onerror=\"window.link='refused'\"></script>" +
                "<script>window.fixtureReady=true</script></body></html>")
        }
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(ui.activity.applicationContext, Uri.fromFile(page).toString(), session) }
        try {
            ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
            ui.runOnIdle { holder.startIfNeeded() }
            waitForScript(holder, "window.fixtureReady", "true")
            assertEquals("\"served\"", js(holder, "window.fromAttachments"))
            assertEquals("\"refused\"", js(holder, "window.offloads"))
            assertEquals("\"refused\"", js(holder, "window.link"))
            assertEquals("null", js(holder, "window.fromOffloads===undefined?null:window.fromOffloads"))
        } finally { ui.runOnIdle { holder.destroy() }; sessionRoot.deleteRecursively() }
    }

    @Test fun navigationPolicyRoutesOnlyExternalSchemes() {
        val intents = mutableListOf<Intent>()
        val context = object : ContextWrapper(ui.activity) {
            override fun getApplicationContext(): Context = this
            override fun startActivity(intent: Intent) { intents += intent }
            override fun startActivity(intent: Intent, options: android.os.Bundle?) { intents += intent }
        }
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(context, "about:blank", fromRecord = false) }
        try {
            for (url in listOf("https://fixture.invalid", "http://fixture.invalid", "about:blank", "file:///inert.html", "blob:https://fixture.invalid/token", "data:text/html,inert", "fixture-external://inert", "https://accounts.google.com/o/oauth2/v2/auth?client_id=fixture")) {
                ui.runOnIdle {
                    intents.clear()
                    val request = object : WebResourceRequest {
                        override fun getUrl() = Uri.parse(url)
                        override fun isForMainFrame() = true
                        override fun isRedirect() = false
                        override fun hasGesture() = true
                        override fun getMethod() = "GET"
                        override fun getRequestHeaders() = emptyMap<String, String>()
                    }
                    val handled = holder.webView.webViewClient.shouldOverrideUrlLoading(holder.webView, request)
                    val name = if (url.contains("accounts.google.com")) "google-auth" else "scheme-${Uri.parse(url).scheme}"
                    observe(name, mapOf("handled" to handled, "intents" to intents.size,
                        "action" to (intents.singleOrNull()?.action ?: ""), "flags" to (intents.singleOrNull()?.flags ?: 0)))
                }
            }
        } finally { ui.runOnIdle { holder.destroy() } }
    }

    @Test fun reloadRefreshesSiblingScriptAndRetainsStorage() = fixture { holder, directory ->
        ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
        ui.runOnIdle { holder.startIfNeeded() }
        waitForScript(holder, "window.generation", "\"first\"")
        ui.waitUntil(10_000) { !holder.isLoading }
        var cacheMode = 0
        var historySize = 0
        ui.runOnIdle { cacheMode = holder.webView.settings.cacheMode; historySize = holder.webView.copyBackForwardList().size }
        js(holder, "localStorage.setItem('engine-fixture','preserved')")
        File(directory, "sibling.js").writeText("window.generation='second';window.fixtureReady=true;")
        ui.runOnIdle { holder.reload() }
        waitForScript(holder, "window.generation", "\"second\"")
        ui.waitUntil(10_000) { !holder.isLoading }
        ui.runOnIdle {
            assertEquals(cacheMode, holder.webView.settings.cacheMode)
            assertEquals(historySize, holder.webView.copyBackForwardList().size)
        }
        assertEquals("\"preserved\"", js(holder, "localStorage.getItem('engine-fixture')"))
    }

    @Test fun touchCallbackUpdatesAndThePageStillReceivesTouches() = fixture { holder, _ ->
        val version = mutableStateOf(1)
        val calls = mutableListOf<Int>()
        ui.setContent {
            val current = version.value
            BrowserWebView(holder.webView, Modifier.fillMaxSize(), onTouchDown = { calls += current })
        }
        ui.runOnIdle { holder.startIfNeeded() }
        waitForScript(holder, "window.fixtureReady", "true")
        fun touch() {
            ui.runOnIdle {
                val now = SystemClock.uptimeMillis()
                listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP).forEachIndexed { index, action ->
                    val event = MotionEvent.obtain(now, now + index * 20, action, 24f, 24f, 0)
                    holder.webView.dispatchTouchEvent(event); event.recycle()
                }
            }
        }
        touch()
        ui.runOnIdle { version.value = 2 }
        ui.waitForIdle()
        touch()
        waitForScript(holder, "window.touches", "2")
        assertEquals(listOf(1, 2), calls)
    }

    @Test fun previewReenablesCookiesAfterAWebAppDisabledThem() {
        ui.runOnIdle {
            val cookies = CookieManager.getInstance()
            val previous = cookies.acceptCookie()
            var holder: WebViewHolder? = null
            try {
                cookies.setAcceptCookie(false)
                holder = WebViewHolder(ui.activity, "about:blank")
                assertTrue("First-party cookies must recover", cookies.acceptCookie())
                assertTrue(cookies.acceptThirdPartyCookies(holder.webView))
            } finally {
                holder?.destroy()
                cookies.setAcceptCookie(previous)
            }
        }
    }

    @Test fun draggingInsideThePageDoesNotMoveOrDismissItsSheet() = fixture { holder, directory ->
        File(directory, "sibling.js").writeText("window.fixtureReady=true;")
        var dismissals = 0
        ui.setContent { androidx.compose.material3.MaterialTheme {
            WebPreviewBottomSheet(holder, onDismiss = { dismissals++ })
        } }
        waitForScript(holder, "window.fixtureReady", "true")
        ui.waitForIdle()
        val location = IntArray(2)
        var x = 0f
        var y = 0f
        var distance = 0f
        ui.runOnIdle {
            holder.webView.getLocationOnScreen(location)
            x = location[0] + holder.webView.width / 2f
            y = location[1] + holder.webView.height / 4f
            distance = holder.webView.height / 3f
        }
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val start = SystemClock.uptimeMillis()
        for (step in 0..12) {
            val action = when (step) { 0 -> MotionEvent.ACTION_DOWN; 12 -> MotionEvent.ACTION_UP; else -> MotionEvent.ACTION_MOVE }
            val event = MotionEvent.obtain(start, SystemClock.uptimeMillis(), action, x, y + distance * step / 12, 0)
            event.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
            try { assertTrue(automation.injectInputEvent(event, true)) } finally { event.recycle() }
            Thread.sleep(16)
        }
        Thread.sleep(500)
        ui.waitForIdle()
        ui.runOnIdle {
            assertEquals("Page flick dismissed the sheet", 0, dismissals)
            val after = IntArray(2)
            holder.webView.getLocationOnScreen(after)
            assertTrue("Page flick moved the sheet", kotlin.math.abs(after[1] - location[1]) <= 2)
        }
        assertEquals("true", js(holder, "window.fixtureReady"))
    }

    @Test fun remotePageDesktopViewport() {
        val server = java.net.ServerSocket(0, 10, java.net.InetAddress.getByName("127.0.0.1"))
        val bytes = "<html><title>Remote fixture</title><meta name='viewport' content='width=device-width'><body><div style='width:1400px'>Wide fixture</div><script>window.fixtureReady=true;</script></body></html>".toByteArray()
        val worker = Thread {
            while (!server.isClosed) {
                try {
                    server.accept().use { socket ->
                        socket.soTimeout = 3_000
                        val reader = socket.getInputStream().bufferedReader()
                        while (!reader.readLine().isNullOrEmpty()) { /* Consume only this fixture request. */ }
                        socket.getOutputStream().apply {
                            write("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nCache-Control: no-store\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
                            write(bytes); flush()
                        }
                    }
                } catch (_: java.io.IOException) { if (server.isClosed) break }
            }
        }.apply { isDaemon = true; start() }
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(ui.activity, "http://127.0.0.1:${server.localPort}/") }
        try {
            ui.runOnIdle {
                @Suppress("DEPRECATION")
                observe("remoteConfiguration", mapOf(
                    "fileAccess" to holder.webView.settings.allowFileAccess,
                    "fileUrlAccess" to holder.webView.settings.allowFileAccessFromFileURLs,
                    "universalFileAccess" to holder.webView.settings.allowUniversalAccessFromFileURLs,
                    "contentAccess" to holder.webView.settings.allowContentAccess,
                    "wideViewport" to holder.webView.settings.useWideViewPort,
                    "overview" to holder.webView.settings.loadWithOverviewMode,
                ))
            }
            ui.setContent { BrowserWebView(holder.webView, Modifier.fillMaxSize()) }
            ui.runOnIdle { holder.startIfNeeded() }
            waitForScript(holder, "window.fixtureReady", "true")
            for (mode in listOf("remoteDesktop", "remoteMobile")) {
                js(holder, "window.modeMarker='old'")
                ui.runOnIdle { holder.toggleDesktopMode() }
                waitForScript(holder, "window.modeMarker===undefined&&window.fixtureReady===true", "true")
                ui.waitUntil(10_000) { !holder.isLoading }
                Thread.sleep(300)
                if (mode == "remoteDesktop") ui.runOnIdle {
                    android.util.Log.i("SenkoPreviewEngineInfo", "desktopAgent:${holder.webView.settings.userAgentString}")
                }
                observe(mode, mapOf(
                    "viewport" to js(holder, "document.querySelector('meta[name=viewport]')?.content"),
                    "styles" to js(holder, "JSON.stringify({root:document.documentElement.style.cssText,body:document.body.style.cssText})"),
                    "cssWidth" to observedWidth(holder),
                ))
            }
        } finally {
            ui.runOnIdle { holder.destroy() }
            server.close(); worker.join(1_000)
        }
    }
}
