package com.usesenko.app.ui.preview

import android.view.MotionEvent
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.browser.BrowserWebView
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class WebPreviewFullscreenTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private fun label(id: Int) = ui.activity.getString(id)

    private fun fixture(action: (WebViewHolder) -> Unit) {
        val directory = File(ui.activity.cacheDir, "fullscreen-preview-${UUID.randomUUID()}").apply { mkdirs() }
        val file = File(directory, "page + #.html").apply {
            writeText("<html><title>Fullscreen fixture</title><meta name='viewport' content='width=device-width'><body style='margin:24px;font:20px sans-serif'><h1>Local preview</h1><p>Native WebView fixture</p><button>Play</button><script>window.fixtureToken='before';</script></body></html>")
        }
        lateinit var holder: WebViewHolder
        ui.runOnIdle { holder = WebViewHolder(ui.activity, android.net.Uri.fromFile(file).toString()) }
        try { action(holder) }
        finally { ui.runOnIdle { holder.destroy() }; directory.deleteRecursively() }
    }

    private fun js(holder: WebViewHolder, script: String): String {
        val done = CountDownLatch(1)
        var result = ""
        ui.runOnIdle { holder.webView.evaluateJavascript(script) { result = it; done.countDown() } }
        assertTrue(done.await(10, TimeUnit.SECONDS))
        return result
    }

    private fun ready(holder: WebViewHolder) {
        ui.waitUntil(15_000) { holder.pageTitle == "Fullscreen fixture" && !holder.isLoading && ui.runOnIdle { holder.webView.hasWindowFocus() } }
    }

    private fun menu(holder: WebViewHolder) {
        if (ui.onAllNodesWithContentDescription(label(R.string.webpreview_more)).fetchSemanticsNodes().isEmpty()) {
            ui.runOnIdle {
                val now = android.os.SystemClock.uptimeMillis()
                for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                    val event = MotionEvent.obtain(now, now + 20, action, 10f, 10f, 0)
                    holder.webView.dispatchTouchEvent(event); event.recycle()
                }
            }
        }
        ui.onNodeWithContentDescription(label(R.string.webpreview_more)).performClick()
    }

    private fun capture(name: String) {
        if (InstrumentationRegistry.getArguments().getString("previewCapture") != "true") return
        ui.waitForIdle()
        Thread.sleep(200)
        for (id in listOf(R.string.webapp_action_exit_fullscreen, R.string.webpreview_reload, R.string.webpreview_open_external, R.string.webpreview_close)) {
            val text = label(id)
            if (ui.onAllNodesWithText(text).fetchSemanticsNodes().size == 1) {
                val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                ui.onNodeWithText(text).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layouts) }
                layouts.firstOrNull()?.layoutInput?.style?.let {
                    android.util.Log.i("SenkoFullscreenCheck", "$text:size=${it.fontSize},weight=${it.fontWeight},line=${it.lineHeight}")
                }
            }
        }
        // Page-finished and JavaScript callbacks can precede Chromium's first painted frame.
        // Require visible fixture text before accepting the native capture.
        var painted: android.graphics.Bitmap? = null
        ui.waitUntil(10_000) {
            val frame = requireNotNull(InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot())
            var darkPixels = 0
            for (y in 40 until frame.height / 4 step 4) for (x in 20 until frame.width - 20 step 4) {
                val pixel = frame.getPixel(x, y)
                if (android.graphics.Color.red(pixel) < 80 && android.graphics.Color.green(pixel) < 80 && android.graphics.Color.blue(pixel) < 80) darkPixels++
            }
            if (darkPixels > 100) { painted = frame; true } else { frame.recycle(); false }
        }
        val bitmap = requireNotNull(painted)
        val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        bitmap.recycle()
        val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
        chunks.forEachIndexed { index, value -> android.util.Log.i("SenkoWebPreviewPNG", "$name|$index|$value") }
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "$name|END|${chunks.size}|$hash")
    }

    @Test fun collapsePreservesTheLoadedPage() = fixture { holder ->
        val fullscreen = mutableStateOf(true)
        var collapses = 0
        var closes = 0
        ui.setContent { MaterialTheme {
            if (fullscreen.value) WebPreviewFullscreenScreen(holder,
                onDismiss = { closes++; fullscreen.value = false },
                onCollapseToSheet = { collapses++; fullscreen.value = false })
            else BrowserWebView(holder.webView, Modifier.fillMaxSize())
        } }
        ready(holder)
        ui.runOnIdle {
            val insets = androidx.core.view.ViewCompat.getRootWindowInsets(holder.webView)
            android.util.Log.i("SenkoFullscreenCheck", "bars:status=${insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.statusBars())},navigation=${insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.navigationBars())};size=${holder.webView.width}x${holder.webView.height}")
        }
        assertEquals("\"kept\"", js(holder, "window.fixtureToken='kept'"))
        capture("fullscreen-local")
        menu(holder)
        capture("fullscreen-menu")
        ui.onNodeWithText(label(R.string.webapp_action_exit_fullscreen)).performClick()
        ui.runOnIdle { assertEquals(1, collapses); assertEquals(0, closes) }
        assertEquals("\"kept\"", js(holder, "window.fixtureToken"))
        assertEquals("true", js(holder, "innerWidth>0&&innerHeight>0"))
    }

    @Test fun optionalCollapseIsAbsentAndCloseDismisses() = fixture { holder ->
        val shown = mutableStateOf(true)
        var closes = 0
        ui.setContent { MaterialTheme {
            if (shown.value) WebPreviewFullscreenScreen(holder, onDismiss = { closes++; shown.value = false })
            else Text("Closed preview")
        } }
        ready(holder)
        menu(holder)
        ui.onNodeWithText(label(R.string.webapp_action_exit_fullscreen)).assertDoesNotExist()
        ui.onNodeWithText(label(R.string.webpreview_close)).performClick()
        ui.onNodeWithText("Closed preview").assertIsDisplayed()
        ui.runOnIdle { assertEquals(1, closes) }
    }

    @Test fun reloadAndStopFollowThePageState() = fixture { holder ->
        ui.setContent { MaterialTheme { WebPreviewFullscreenScreen(holder, onDismiss = {}) } }
        ready(holder)
        js(holder, "window.fixtureToken='changed'")
        menu(holder)
        ui.onNodeWithText(label(R.string.webpreview_reload)).performClick()
        ui.waitUntil(15_000) { js(holder, "window.fixtureToken") == "\"before\"" }
        ready(holder)
        ui.runOnIdle { holder.webView.webViewClient.onPageStarted(holder.webView, holder.currentUrl, null) }
        menu(holder)
        capture("fullscreen-loading-menu")
        ui.onNodeWithText(label(R.string.webpreview_stop)).performClick()
        ui.waitUntil(10_000) { !holder.isLoading }
    }

    @Test fun systemBackReportsItsDismissalChoice() = fixture { holder ->
        val shown = mutableStateOf(true)
        var closes = 0
        var collapses = 0
        ui.setContent { MaterialTheme {
            if (shown.value) WebPreviewFullscreenScreen(holder,
                onDismiss = { closes++; shown.value = false },
                onCollapseToSheet = { collapses++; shown.value = false })
            else Text("Returned from preview")
        } }
        ready(holder)
        androidx.test.espresso.Espresso.pressBack()
        ui.onNodeWithText("Returned from preview").assertIsDisplayed()
        ui.runOnIdle {
            android.util.Log.i("SenkoFullscreenCheck", "back:closes=$closes,collapses=$collapses")
            assertEquals(0, closes)
            assertEquals(1, collapses)
        }
    }

    @Test fun systemBackWithoutCollapseCloses() = fixture { holder ->
        val shown = mutableStateOf(true)
        var closes = 0
        ui.setContent { MaterialTheme {
            if (shown.value) WebPreviewFullscreenScreen(holder, onDismiss = { closes++; shown.value = false })
            else Text("Closed by back")
        } }
        ready(holder)
        androidx.test.espresso.Espresso.pressBack()
        ui.onNodeWithText("Closed by back").assertIsDisplayed()
        ui.runOnIdle { assertEquals(1, closes) }
    }

    @Test fun controlsAndInsetsAfterSettling() = fixture { holder ->
        ui.setContent { MaterialTheme { WebPreviewFullscreenScreen(holder, onDismiss = {}) } }
        ready(holder)
        Thread.sleep(4_500)
        ui.waitForIdle()
        val before = ui.onAllNodesWithContentDescription(label(R.string.webpreview_more)).fetchSemanticsNodes().size
        assertEquals(1, before)
        ui.runOnIdle {
            val insets = androidx.core.view.ViewCompat.getRootWindowInsets(holder.webView)
            assertEquals(true, insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.statusBars()))
            assertEquals(true, insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.navigationBars()))
            android.util.Log.i("SenkoFullscreenCheck", "settled:more=$before,status=${insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.statusBars())},navigation=${insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.navigationBars())}")
            val now = android.os.SystemClock.uptimeMillis()
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val event = MotionEvent.obtain(now, now + 20, action, 10f, 10f, 0)
                holder.webView.dispatchTouchEvent(event); event.recycle()
            }
        }
        ui.waitForIdle()
        val after = ui.onAllNodesWithContentDescription(label(R.string.webpreview_more)).fetchSemanticsNodes().size
        assertEquals(1, after)
        ui.runOnIdle {
            val insets = androidx.core.view.ViewCompat.getRootWindowInsets(holder.webView)
            assertEquals(true, insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.statusBars()))
            assertEquals(true, insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.navigationBars()))
        }
        android.util.Log.i("SenkoFullscreenCheck", "afterPageTouch:more=$after")
        capture("fullscreen-settled")
    }
}
