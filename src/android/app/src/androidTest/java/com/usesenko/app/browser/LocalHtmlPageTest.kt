package com.usesenko.app.browser

import android.webkit.WebView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.preview.LocalHtmlPage
import com.usesenko.app.ui.chat.ChatLinkResolver
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume

@RunWith(AndroidJUnit4::class)
class LocalHtmlPageTest {
    @Test fun localHtmlRunsScriptsLoadsSiblingAssetsAndUsesStorage() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.filesDir, "html-test-${UUID.randomUUID()}").apply { mkdirs() }
        val page = File(dir, "game + #.html").apply {
            writeText("""<html><meta name="viewport" content="width=device-width"><body><button id="play">Start</button><script src="game.js"></script></body></html>""")
        }
        File(dir, "game.js").writeText("""localStorage.setItem('ready','yes');document.querySelector('#play').onclick=()=>document.body.dataset.playing='yes';window.ready=localStorage.getItem('ready');""")
        val view = withContext(Dispatchers.Main) {
            WebView(context).also { it.layout(0, 0, 480, 800); LocalHtmlPage.load(it, page, notes = com.usesenko.app.ui.components.SenkoPassingNoteState()) }
        }
        suspend fun js(script: String): String = withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { continuation ->
                view.evaluateJavascript(script) { if (continuation.isActive) continuation.resume(it) }
            }
        }
        try {
            withTimeout(15_000) { while (js("window.ready") != "\"yes\"") delay(100) }
            assertEquals("\"yes\"", js("document.querySelector('#play').click();document.body.dataset.playing"))
            assertFalse(withContext(Dispatchers.Main) { view.settings.allowFileAccess })
            assertTrue(js("location.href").contains(".senko.invalid/"))
        } finally {
            withContext(Dispatchers.Main) { view.destroy() }
            dir.deleteRecursively()
        }
    }

    @Test fun savedShortcutResolvesTheOwningWorkspace() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val session = "shortcut-test-${UUID.randomUUID()}"
        val dir = File(context.filesDir, "senko-sessions/$session/workspace").apply { mkdirs() }
        val page = File(dir, "game + #.html").apply { writeText("<html>Game</html>") }
        try {
            val record = com.usesenko.app.data.db.WebAppShortcutEntity(
                id = "test", htmlPath = "/var/senko/workspace/game + #.html",
                pathScope = "session_attachment", scopeContext = session, title = "Game",
                iconRef = "preset:game", iconCachePath = null, createdAt = 0, sourceSessionId = session,
            )
            assertEquals(page.canonicalFile, com.usesenko.app.webapp.WebAppPathResolver.resolve(context, record)?.canonicalFile)
        } finally { dir.parentFile?.deleteRecursively() }
    }

    @Test fun fileLinksAreCanonicalAndCannotCrossChatBoundaries() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val session = "html-routing-test"
        val root = File(context.filesDir, "senko-sessions/$session/workspace")
        assertEquals("senko://workspace/game%20%2B%20%23.html",
            ChatLinkResolver.sessionHtmlUrl(File(root, "game + #.html"), session, context))
        assertNull(ChatLinkResolver.sessionHtmlUrl(File(root, "../../another/workspace/game.html"), session, context))
        assertNull(ChatLinkResolver.sessionHtmlUrl(File(root, "game.html"), null, context))
    }
}
