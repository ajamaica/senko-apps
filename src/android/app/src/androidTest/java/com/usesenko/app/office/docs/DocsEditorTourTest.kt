package com.usesenko.app.office.docs

import android.app.Activity
import android.graphics.Bitmap
import android.os.SystemClock
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.ui.OfficeDocumentsScreen
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * D2's final screenshots from the real entry point: the Office documents list, a tap on the document's row, and the
 * Docs editor that opens (WordCraft, the default). The same states as the approved iOS shots. `-e d2Shots light|dark`
 * only (the caller sets the emulator's night mode). iOS: DocsCanvasPrototypeUITests.testFinalShotsFromTheDocumentsList.
 */
@RunWith(AndroidJUnit4::class)
class DocsEditorTourTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private var host: ActivityScenario<OfficeEditorActivity>? = null
    private val made = mutableListOf<File>()

    @After
    fun tearDown() {
        resumed()?.takeIf { it is OfficeEditorActivity }?.let { activity -> instrumentation.runOnMainSync { activity.finish() } }
        host?.close()
        made.forEach { it.delete() }
    }

    private fun <T> onMain(work: () -> T): T {
        var result: T? = null
        instrumentation.runOnMainSync { result = work() }
        @Suppress("UNCHECKED_CAST")
        return result as T
    }

    private fun resumed(): Activity? = onMain {
        ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull()
    }

    private fun shot(name: String) {
        SystemClock.sleep(1500)
        val appearance = InstrumentationRegistry.getArguments().getString("d2Shots") ?: "light"
        val folder = File(instrumentation.targetContext.getExternalFilesDir(null), "d2b-shots").apply { mkdirs() }
        instrumentation.uiAutomation.takeScreenshot()?.let { bitmap ->
            File(folder, "android-phone-$appearance-final-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
    }

    @Test
    fun shotsFromTheDocumentsList() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("d2Shots") != null)
        val target = instrumentation.targetContext
        val file = File(OfficeEnvironment.documentsDir(target).apply { mkdirs() }, "Coffee Culture.docx")
        instrumentation.context.assets.open("prototype/d2b-rich.docx").use { input -> file.outputStream().use { input.copyTo(it) } }
        made += file
        // The documents list, hosted in a window of the app (as the Sheets flow tests host it).
        val holder = File(target.cacheDir, "d2-tour-host").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { instrumentation.context.assets.open("templates/blank.docx").use { writeBytes(it.readBytes()) } }
        made += doc
        host = ActivityScenario.launch(OfficeEditorActivity.intent(target, doc))
        host!!.onActivity { (it as ComponentActivity).setContent { SenkoTheme { OfficeDocumentsScreen {} } } }
        waitFor(10_000) { node("office.document.Coffee Culture") } ?: throw AssertionError("the document isn't in the list")
        shot("0-documents")
        click("office.document.Coffee Culture")

        // The Docs editor the row opened: WordCraft's canvas, laid out.
        val editor = waitFor(30_000) {
            (resumed() as? OfficeEditorActivity)?.takeIf { activity ->
                onMain { canvas(activity)?.let { it.width > 0 && it.session.pages.isNotEmpty() } == true }
            }
        } ?: throw AssertionError("the editor didn't open on WordCraft")
        val view = onMain { canvas(editor)!! }
        val session = view.session
        assertTrue(text(session).contains("Seattle Coffee Culture"))
        shot("1-top")

        val connection = onMain {
            view.requestFocus()
            session.tap(0, 300f, 200f)
            // The keyboard, as a tap on the page shows it.
            editor.getSystemService(android.view.inputmethod.InputMethodManager::class.java).showSoftInput(view, 0)
            view.onCreateInputConnection(EditorInfo())!!
        }
        idle(session)
        shot("2-caret-keyboard")
        onMain { session.selectWord(0, 150f, 184f) }
        idle(session)
        shot("3-word-selected")
        // The edit menu over the selected word (review C-1).
        onMain { view.showEditMenu() }
        shot("7-edit-menu")
        onMain { view.dismissEditMenu() }
        onMain { session.tap(0, 540f, 200f) }
        idle(session)
        onMain { connection.commitText("\nA new sentence typed on WordCraft.", 1) }
        idle(session)
        if (node("office.editor.format") != null) {
            click("office.editor.format")
            idle(800)
            node("office.format.tab.styles")?.let { click("office.format.tab.styles") }
            node("office.format.style.Heading1")?.let { click("office.format.style.Heading1") }
            idle(session)
            shot("5-format-sheet")
            node("office.format.close")?.let { click("office.format.close") }
        }
        onMain { session.selectWord(0, 150f, 184f) }
        idle(session)
        onMain { session.perform(OfficeCommand.BOLD) }
        idle(session)
        shot("4-typed-bold-heading1")
        typeJapanese(connection, session)
    }

    private fun typeJapanese(connection: InputConnection, session: DocsCanvasSession) {
        onMain { session.tap(0, 540f, 200f) }
        idle(session)
        onMain { connection.setComposingText("にほんご", 1) }
        shot("6-japanese-marked")
        onMain { connection.finishComposingText() }
        idle(session)
    }

    private fun canvas(activity: Activity): DocsCanvasView? = activity.window.decorView.findViewWithTag(DocsCanvasView.TAG)

    private fun idle(session: DocsCanvasSession) = runBlocking { withContext(Dispatchers.Main) { session.idle() } }

    private fun text(session: DocsCanvasSession): String = runBlocking { withContext(Dispatchers.Main) { session.text() } }
}
