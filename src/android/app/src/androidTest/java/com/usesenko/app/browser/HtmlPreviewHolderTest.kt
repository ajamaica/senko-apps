package com.usesenko.app.browser

import androidx.compose.foundation.layout.fillMaxSize
import android.content.Intent
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.MainActivity
import com.usesenko.app.ui.preview.WebViewHolder
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.coroutines.resume

@RunWith(AndroidJUnit4::class)
class HtmlPreviewHolderTest {
    @Test fun attachedPreviewLoadsWhenFirstLayoutArrives() = checkPreview(false)
    @Test fun composePreviewHasUsableCssViewport() = checkPreview(true)

    private fun checkPreview(inCompose: Boolean) = runBlocking {
        check(android.os.Build.FINGERPRINT.contains("generic") || android.os.Build.MODEL.contains("sdk") || android.os.Build.HARDWARE in setOf("ranchu", "goldfish"))
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.cacheDir, "holder-test-${java.util.UUID.randomUUID()}").apply { mkdirs() }
        // Optional device-game fixture for manual reproduction; CI uses the
        // self-contained page below and never depends on device user data.
        val externalFixture = InstrumentationRegistry.getArguments().getString("fixtureDir")?.let(::File)
        val useBird = externalFixture != null
        if (externalFixture != null) externalFixture.copyRecursively(dir, overwrite = true)
        else {
            File(dir, "index.html").writeText("""<html><meta name="viewport" content="width=device-width"><style>html,body{height:100%;margin:0;overflow:hidden}canvas{display:block;width:100%;height:80dvh}</style><body><canvas id="game"></canvas><button id="startBtn">Play</button><script src="game.js"></script></body></html>""")
            File(dir, "game.js").writeText("""let state='menu';localStorage.setItem('ready','yes');document.querySelector('#startBtn').onclick=()=>state='play';document.querySelector('#game').height=innerHeight;""")
        }
        val page = File(dir, "game + #.html")
        File(dir, "index.html").copyTo(page, overwrite = true)
        val scenario = ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java))
        var holder: WebViewHolder? = null
        try {
            scenario.onActivity { activity ->
                holder = WebViewHolder(activity, android.net.Uri.fromFile(page).toString())
                if (inCompose) {
                    val root = androidx.compose.ui.platform.ComposeView(activity).apply {
                        setContent {
                            com.usesenko.app.ui.browser.BrowserWebView(
                                webView = holder!!.webView,
                                modifier = androidx.compose.ui.Modifier.fillMaxSize(),
                            )
                            androidx.compose.runtime.LaunchedEffect(Unit) { holder!!.startIfNeeded() }
                        }
                    }
                    activity.setContentView(root)
                    val exact = android.view.View.MeasureSpec.EXACTLY
                    root.measure(android.view.View.MeasureSpec.makeMeasureSpec(900, exact), android.view.View.MeasureSpec.makeMeasureSpec(1600, exact))
                    root.layout(0, 0, 900, 1600)
                } else {
                    activity.setContentView(holder!!.webView)
                    assertTrue(holder!!.webView.isAttachedToWindow)
                    assertEquals(0, holder!!.webView.height)
                    holder!!.startIfNeeded()
                    holder!!.webView.layout(0, 0, 900, 1600)
                }
            }
            suspend fun js(script: String): String = withContext(Dispatchers.Main) {
                suspendCancellableCoroutine { continuation -> holder!!.webView.evaluateJavascript(script) { if (continuation.isActive) continuation.resume(it) } }
            }
            try {
                withTimeout(15_000) {
                    while (js("typeof state !== 'undefined' && document.querySelector('#game').height > 0") != "true") delay(100)
                }
            } catch (e: TimeoutCancellationException) {
                val details = js("JSON.stringify({url:location.href,ready:document.readyState,state:typeof state,html:document.documentElement.outerHTML.slice(0,300),height:innerHeight,storage:(()=>{try{return localStorage.length}catch(e){return String(e)}})()})")
                throw AssertionError("Preview failed: $details; attached=${holder!!.webView.isAttachedToWindow} size=${holder!!.webView.width}x${holder!!.webView.height}", e)
            }
            assertEquals("true", js("document.body.getBoundingClientRect().height > 0 && document.querySelector('#game').getBoundingClientRect().height > 0"))
            assertEquals("true", js("document.querySelector('#startBtn').click();state === 'ready' || state === 'play'"))
            if (useBird) assertEquals("true", js("sound=false;flap();state === 'play'"))
            assertEquals("true", js("localStorage.setItem('preview-test','ok');localStorage.getItem('preview-test') === 'ok'"))
        } finally {
            withContext(Dispatchers.Main) { holder?.destroy() }
            scenario.close()
            dir.deleteRecursively()
        }
    }
}
