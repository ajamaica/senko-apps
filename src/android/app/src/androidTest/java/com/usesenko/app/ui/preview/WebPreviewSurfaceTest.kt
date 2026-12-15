package com.usesenko.app.ui.preview

import android.content.ContextWrapper
import android.content.Intent
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import com.usesenko.app.R
import com.usesenko.app.ui.browser.BrowserWebView
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class WebPreviewSurfaceTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private fun label(id: Int) = ui.activity.getString(id)
    private fun menu() { ui.onNodeWithContentDescription(label(R.string.webpreview_more)).performClick() }
    private fun select(id: Int) { menu(); ui.onNodeWithText(label(id)).performClick(); ui.waitForIdle() }

    @Test fun toolbarRoutesActionsAndReflectsLoadingAndDesktopState() {
        val loading = mutableStateOf(false)
        val desktop = mutableStateOf(false)
        val events = mutableListOf<String>()
        ui.setContent { MaterialTheme {
            WebPreviewToolbar("Fixture page", "https://fixture.invalid/path", loading.value, desktop.value,
                onClose = { events += "close" }, onReload = { events += "reload" }, onStop = { events += "stop" },
                onOpenExternal = { events += "external" }, onToggleDesktop = { desktop.value = !desktop.value; events += "desktop" },
                onPinToHome = { events += "pin" }, onExpand = { events += "expand" })
        } }
        ui.onNodeWithText("Fixture page").assertIsDisplayed()
        capture("toolbar-idle")
        menu()
        capture("toolbar-menu")
        ui.onNodeWithText(label(R.string.webpreview_reload)).performClick()
        ui.runOnIdle { loading.value = true }
        capture("toolbar-loading")
        ui.onNodeWithContentDescription(label(R.string.webpreview_stop)).performClick()
        select(R.string.webpreview_desktop_site)
        select(R.string.webpreview_mobile_site)
        select(R.string.webpreview_open_external)
        select(R.string.webpreview_pin_to_home)
        select(R.string.webpreview_open_fullscreen)
        ui.onNodeWithContentDescription(label(R.string.webpreview_close)).performClick()
        ui.runOnIdle { assertEquals(listOf("reload", "stop", "desktop", "desktop", "external", "pin", "expand", "close"), events) }
    }

    @Test fun optionalActionsAreAbsentAndBothTitleAndAddressAreVisible() {
        ui.setContent { MaterialTheme {
            WebPreviewToolbar("Fixture page", "https://fixture.invalid/path", false, false,
                onClose = {}, onReload = {}, onStop = {}, onOpenExternal = {}, onToggleDesktop = {}, onExpand = null)
        } }
        ui.onNodeWithText("Fixture page").assertIsDisplayed()
        ui.onNodeWithText("https://fixture.invalid/path").assertIsDisplayed()
        menu()
        ui.onNodeWithText(label(R.string.webpreview_pin_to_home)).assertDoesNotExist()
        ui.onNodeWithText(label(R.string.webpreview_open_fullscreen)).assertDoesNotExist()
    }

    @Test fun externalBrowserIntentUsesTheRequestedAddress() {
        var captured: Intent? = null
        val context = object : ContextWrapper(ui.activity) {
            override fun startActivity(intent: Intent) { captured = intent }
        }
        ui.runOnIdle { openExternalFromSheet(context, "https://fixture.invalid/a?inert=yes") }
        val intent = requireNotNull(captured)
        android.util.Log.i("SenkoWebPreviewCheck", "external:${intent.action}|${intent.dataString}|${intent.`package`}|${intent.flags}")
        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals("https://fixture.invalid/a?inert=yes", intent.dataString)
        assertNull(intent.`package`)
        assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK, intent.flags)
    }

    @Test fun fileBrowserIntentsGrantAccessWithoutExposingFileUrls() {
        val directory = File(ui.activity.filesDir, "senko-sessions/external-preview-${UUID.randomUUID()}/workspace").apply { mkdirs() }
        val intents = mutableListOf<Intent>()
        val context = object : ContextWrapper(ui.activity) {
            override fun startActivity(intent: Intent) { intents += intent }
        }
        try {
            for ((name, mime) in listOf("page + #.html" to "text/html", "document.pdf" to "application/pdf", "unknown.inert" to "text/html")) {
                val file = File(directory, name).apply { writeText("inert") }
                ui.runOnIdle {
                    val holder = WebViewHolder(ui.activity, android.net.Uri.fromFile(file).toString())
                    try { openExternalFromSheet(context, holder) } finally { holder.destroy() }
                }
                val intent = requireNotNull(intents.lastOrNull())
                assertEquals(Intent.ACTION_VIEW, intent.action)
                assertEquals("content", intent.data?.scheme)
                assertEquals("${context.packageName}.fileprovider", intent.data?.authority)
                assertEquals(mime, intent.type)
                assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION, intent.flags)
                assertEquals("inert", context.contentResolver.openInputStream(requireNotNull(intent.data))?.bufferedReader()?.use { it.readText() })
                intents.clear()
            }
        } finally { directory.parentFile?.deleteRecursively() }
    }

    @Test fun unavailableExternalActivityDoesNotEscapeTheMenuAction() {
        var attempted = false
        val context = object : ContextWrapper(ui.activity) {
            override fun startActivity(intent: Intent) { attempted = true; throw android.content.ActivityNotFoundException("inert fixture") }
        }
        ui.runOnIdle { openExternalFromSheet(context, "https://fixture.invalid") }
        assertTrue(attempted)
    }

    @Test fun largerTextFitsInTheToolbarAndMenu() {
        ui.setContent {
            val density = androidx.compose.ui.platform.LocalDensity.current
            androidx.compose.runtime.CompositionLocalProvider(
                androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.unit.Density(density.density, fontScale = 2f)
            ) {
                MaterialTheme {
                    WebPreviewToolbar("Page", "site.test", false, false, onClose = {}, onReload = {}, onStop = {},
                        onOpenExternal = {}, onToggleDesktop = {}, onExpand = {})
                }
            }
        }
        fun fits(text: String) {
            val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            ui.onNodeWithText(text).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertFalse("$text is vertically clipped", layouts.single().didOverflowHeight)
            assertTrue("$text is fully visible", ui.onNodeWithText(text).fetchSemanticsNode().boundsInRoot.height >= layouts.single().size.height - 1)
        }
        fits("Page"); fits("site.test")
        menu()
        ui.onNodeWithText(label(R.string.webpreview_open_external)).performScrollTo()
        fits(label(R.string.webpreview_open_external))
    }

    private fun capture(name: String) {
        val instrumentation = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation()
        if (androidx.test.platform.app.InstrumentationRegistry.getArguments().getString("previewCapture") != "true") return
        ui.waitForIdle()
        for (text in listOf("Fixture page", "https://fixture.invalid/path", label(R.string.webpreview_open_external))) {
            val nodes = ui.onAllNodesWithText(text).fetchSemanticsNodes()
            if (nodes.size == 1) {
                val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                ui.onNodeWithText(text).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layouts) }
                layouts.firstOrNull()?.layoutInput?.style?.let {
                    android.util.Log.i("SenkoWebPreviewCheck", "text:$text|size=${it.fontSize}|weight=${it.fontWeight}|line=${it.lineHeight}")
                }
            }
        }
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val output = java.io.ByteArrayOutputStream()
        bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, output)
        bitmap.recycle()
        val encoded = android.util.Base64.encodeToString(output.toByteArray(), android.util.Base64.NO_WRAP)
        val chunks = encoded.chunked(2000)
        chunks.forEachIndexed { index, chunk -> android.util.Log.i("SenkoWebPreviewPNG", "$name|$index|$chunk") }
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(output.toByteArray()).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "$name|END|${chunks.size}|$digest")
    }

    private fun javascript(holder: WebViewHolder, script: String): String {
        val done = CountDownLatch(1)
        var value = ""
        ui.runOnIdle { holder.webView.evaluateJavascript(script) { value = it; done.countDown() } }
        assertTrue("JavaScript callback", done.await(10, TimeUnit.SECONDS))
        return value
    }

    @Test fun localHtmlSurvivesTheSheetToFullscreenHandoff() {
        val directory = File(ui.activity.cacheDir, "preview-surface-${UUID.randomUUID()}").apply { mkdirs() }
        val file = File(directory, "game + #.html").apply {
            writeText("<html><title>Inert preview</title><meta name='viewport' content='width=device-width'><script src='game.js'></script><body>Fixture</body></html>")
        }
        File(directory, "game.js").writeText("window.fixtureToken='before';localStorage.setItem('fixture','ready');")
        lateinit var holder: WebViewHolder
        val fullscreen = mutableStateOf(false)
        val closed = mutableStateOf(false)
        var expansions = 0
        ui.runOnIdle { holder = WebViewHolder(ui.activity, android.net.Uri.fromFile(file).toString()) }
        try {
            ui.setContent { MaterialTheme {
                when {
                    closed.value -> Text("Closed fixture")
                    fullscreen.value -> BrowserWebView(holder.webView, Modifier.fillMaxSize())
                    else -> WebPreviewBottomSheet(holder, onDismiss = { closed.value = true },
                        onExpandFullscreen = { expansions++; fullscreen.value = true }, fallbackTitle = "Loading fixture", pinSessionId = "preview-fixture")
                }
            } }
            ui.waitUntil(15_000) { holder.pageTitle == "Inert preview" && !holder.isLoading }
            assertEquals("\"ready\"", javascript(holder, "localStorage.getItem('fixture')"))
            assertEquals("\"after\"", javascript(holder, "window.fixtureToken='after'"))
            capture("local-sheet")
            menu()
            android.util.Log.i("SenkoWebPreviewCheck", "sheet-pin-count=${ui.onAllNodesWithText(label(R.string.webpreview_pin_to_home)).fetchSemanticsNodes().size};url=${holder.currentUrl}")
            ui.onNodeWithText(label(R.string.webpreview_pin_to_home)).assertDoesNotExist()
            ui.onNodeWithText(label(R.string.webpreview_open_fullscreen)).performClick()
            ui.runOnIdle { assertEquals(1, expansions) }
            assertEquals("\"after\"", javascript(holder, "window.fixtureToken"))
            assertEquals("true", javascript(holder, "innerWidth>0 && innerHeight>0"))
        } finally {
            ui.runOnIdle { closed.value = true }
            ui.waitForIdle()
            ui.runOnIdle { holder.destroy() }
            directory.deleteRecursively()
        }
    }
}
