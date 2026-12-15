package com.usesenko.app.webapp

import android.app.Activity
import android.app.Instrumentation
import android.content.ComponentName
import android.content.Intent
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/**
 * The saved-web-app screen trusts nothing an intent carries but a saved shortcut's id: a made-up id or extra fields open
 * no page, start no chat and change no session; a real id opens only what its saved record names.
 */
class WebAppIntentBoundaryTest {
    @get:Rule val ui = createEmptyComposeRule()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val app get() = context.applicationContext as SenkoApp
    private val main = Instrumentation.ActivityMonitor(MainActivity::class.java.name, Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null), true)

    @Before fun watchMain() { instrumentation.addMonitor(main) }
    @After fun stopWatching() { instrumentation.removeMonitor(main) }

    private fun sessions() = runBlocking { app.chatRepository.observeSessions().first().map { it.id to it.updatedAt }.toSet() }
    private fun views(view: View): List<View> = listOf(view) + if (view is ViewGroup) (0 until view.childCount).flatMap { views(view.getChildAt(it)) } else emptyList()
    private fun hostile(id: String?) = Intent(context, WebAppActivity::class.java).setAction(WebAppActivity.ACTION_OPEN_WEBAPP).apply {
        if (id != null) putExtra(WebAppActivity.EXTRA_SHORTCUT_ID, id)
        putExtra("webapp_owner_session", "victim-session")
        putExtra("session_id", "victim-session")
        putExtra("url", "https://example.invalid/")
        putExtra("path", "/data/data/com.usesenko.app/databases/senko.db")
        putExtra("html_path", "/var/senko/shared/other.html")
    }

    private fun opensNothing(intent: Intent) {
        val before = sessions()
        val scenario = ActivityScenario.launch<WebAppActivity>(intent)
        try {
            ui.waitUntil(10_000) {
                ui.onAllNodesWithText(context.getString(R.string.webapp_source_missing_title)).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()
            }
            scenario.onActivity { assertTrue("no page is loaded", views(it.window.decorView).none { view -> view is WebView }) }
            assertEquals("nothing started a chat", 0, main.hits)
            assertEquals("no session changed", before, sessions())
        } finally { scenario.close() }
    }

    @Test fun theScreenCannotBeStartedByAnotherApp() {
        val info = context.packageManager.getActivityInfo(ComponentName(context, WebAppActivity::class.java), 0)
        assertFalse(info.exported)
        val outside = Intent(WebAppActivity.ACTION_OPEN_WEBAPP).addCategory(Intent.CATEGORY_DEFAULT)
        assertTrue("the action resolves to nothing", context.packageManager.queryIntentActivities(outside, 0).isEmpty())
    }

    @Test fun aMadeUpIdWithExtraFieldsOpensNothing() {
        opensNothing(hostile(UUID.randomUUID().toString()))
        opensNothing(hostile("../../databases/senko.db"))
        opensNothing(hostile(null))
        opensNothing(Intent(context, WebAppActivity::class.java).putExtra(WebAppActivity.EXTRA_SHORTCUT_ID, UUID.randomUUID().toString()))
    }

    @Test fun aSavedIdOpensOnlyWhatItsRecordNames() {
        val session = "web-app-boundary-${UUID.randomUUID()}"
        val folder = File(context.filesDir, "senko-sessions/$session/workspace").apply { mkdirs() }
        File(folder, "saved.html").writeText("<html><body>Saved<script>window.fixtureToken='saved'</script></body></html>")
        val shortcut = runBlocking { app.webAppShortcutRepository.create(
            htmlPath = "/var/senko/workspace/saved.html", pathScope = "session_attachment", scopeContext = session,
            title = "Boundary fixture", iconRef = "preset:game", iconCachePath = null, sourceSessionId = session,
        ) }
        val before = sessions()
        val scenario = ActivityScenario.launch<WebAppActivity>(hostile(shortcut.id))
        try {
            var web: WebView? = null
            ui.waitUntil(15_000) { scenario.onActivity { web = views(it.window.decorView).filterIsInstance<WebView>().firstOrNull() }; web != null }
            var url: String? = null
            ui.waitUntil(15_000) { instrumentation.runOnMainSync { url = web!!.url }; url != null }
            assertEquals("https://appassets.androidplatform.net/saved.html", url)
            assertEquals(0, main.hits)
            assertEquals(before, sessions())
        } finally {
            scenario.close()
            runBlocking { app.webAppShortcutRepository.delete(shortcut.id) }
            folder.parentFile?.deleteRecursively()
        }
        assertNull(runBlocking { app.webAppShortcutRepository.get(shortcut.id) })
    }
}
