package com.usesenko.app.office.docs

import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Bundle
import android.os.LocaleList
import android.view.accessibility.AccessibilityNodeInfo
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.SenkoApp
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.docs.ask.DocsDocumentId
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Phase 5 Task 7: Ask Senko's screenshots in the Docs editor on the real activity and the shared chat panel, answering
 * from the built-in script (`docsAskFake=YES`: Senko reads the outline, appends "Next steps from Senko", then replies).
 * Runs only with `-e p5 <layout>:<suffix>`; the host sets the window, posture and font scale. The suffix picks the theme
 * (`dark`) and the app language (`rtl` → Arabic), both put back after. Files `android-docs-<layout>-<state>-<suffix>.png`
 * in files/p5-shots.
 *
 * - `phone`, `landscape`, `short`: the editor, ⋯ open (Share inside on a compact width), half, typing (the panel's
 *   keyboard), collapsed after Senko's edit (the appended section must show above the sheet), and back (Back closed the
 *   panel and the page's keyboard and keyboard bar returned).
 * - `tablet`, `fold`: the editor, the side or beyond-hinge panel at open, typing (under the bar and ribbon), and after the
 *   edit.
 */
@RunWith(AndroidJUnit4::class)
class DocsAskScreenshotPass {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val arg: String? get() = InstrumentationRegistry.getArguments().getString("p5")
    private val folder get() = File(context.filesDir, "p5-shots").apply { mkdirs() }
    private var themeMode = 0
    private var file: File? = null
    private var scenario: ActivityScenario<OfficeEditorActivity>? = null

    @Before fun setUp() {
        assumeTrue("run with -e p5 <layout>:<suffix>", arg != null)
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
    }

    @After fun tearDown() {
        if (arg == null) return
        scenario?.close()
        idle(800)
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        onMain { context.getSystemService(android.app.LocaleManager::class.java).applicationLocales = LocaleList.getEmptyLocaleList() }
        val chats = (context.applicationContext as SenkoApp).chatRepositoryOrNull
        val made = file ?: return
        val id = DocsDocumentId.stored(made)
        if (chats != null && id != null) runBlocking {
            while (true) {
                val row = chats.newestSessionForDocument("docs", id) ?: break
                chats.deleteSession(row.id)
                onMain { ChatViewModelStore.release(row.id) }
            }
        }
        made.delete()
    }

    private data class Run(val layout: String, val suffix: String) {
        val wide get() = layout == "tablet" || layout == "fold"
        fun name(state: String?) = listOf("android-docs", layout, state, suffix).filter { !it.isNullOrEmpty() }.joinToString("-")
    }

    private fun <T> onActivity(block: (OfficeEditorActivity) -> T): T {
        var out: Result<T>? = null
        scenario!!.onActivity { out = runCatching { block(it) } }
        return out!!.getOrThrow()
    }

    private val chat: ChatViewModel? get() = onActivity { it.askPanel.session?.vm?.value }
    private val holding: Boolean get() = onActivity { it.shortcutModel?.askHolding == true }
    private fun imeVisible(): Boolean = onActivity {
        ViewCompat.getRootWindowInsets(it.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true
    }
    private fun hideKeyboard() {
        onActivity { ViewCompat.getWindowInsetsController(it.window.decorView)?.hide(WindowInsetsCompat.Type.ime()) }
        waitFor(5_000) { true.takeIf { !imeVisible() } }
    }
    private fun bounds(tag: String): Rect? = node(tag)?.let { n -> Rect().also(n::getBoundsInScreen) }

    private fun shoot(name: String) {
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun waitForChat() {
        waitFor(15_000) { node("docs.ask.panel") } ?: throw AssertionError("no Ask Senko panel")
        waitFor(15_000) { node("docs.ask.field")?.takeIf { chat != null } } ?: throw AssertionError("the panel's chat never attached")
        idle(600)
    }

    @Test fun docs() {
        val parts = arg!!.split(":")
        val run = Run(parts[0], parts.getOrElse(1) { "" })
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (run.suffix.contains("dark")) 2 else 1).commit()
        if (run.suffix.contains("rtl")) {
            onMain { context.getSystemService(android.app.LocaleManager::class.java).applicationLocales = LocaleList.forLanguageTags("ar") }
            idle(800)
        }
        val documents = OfficeEnvironment.documentsDir(context).apply { mkdirs() }
        val made = File(documents, "Team offsite plan.docx").apply { writeBytes(OfficeTestAssets.docx(DOCUMENT)) }
        file = made
        val intent = OfficeEditorActivity.intent(context, made).putExtra(OfficeEditorActivity.EXTRA_FAKE_ASK, "YES")
        scenario = ActivityScenario.launch(intent)
        waitFor(20_000) {
            true.takeIf { runCatching { onActivity { a -> a.shortcutModel?.wordcraft?.let { it.isOpen && it.pages.isNotEmpty() } } }.getOrNull() == true }
        } ?: throw AssertionError("the editor never showed the document")
        idle(1_000)
        shoot(run.name("editor"))

        if (!run.wide) {
            val done = bounds("office.editor.done") ?: throw AssertionError("no Done")
            click("office.editor.more")
            waitFor { node("office.editor.rename") } ?: throw AssertionError("no ⋯ menu")
            shoot(run.name("more"))
            // A tap outside, in the bar's middle (a key event would leave touch mode and ring the focused button).
            val width = onActivity { it.window.decorView.width }
            shell("input tap ${width / 2} ${done.centerY()}")
            waitFor { true.takeIf { node("office.editor.rename") == null } } ?: throw AssertionError("⋯ stayed")
        }

        click("office.editor.topDraft")
        waitForChat()
        shoot(run.name(if (run.wide) "open" else "half"))

        val field = node("docs.ask.field") ?: throw AssertionError("no field")
        field.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        val text = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, MESSAGE) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, text)) { "the field refused the text" }
        waitFor { chat?.inputText?.value?.takeIf { it == MESSAGE } } ?: throw AssertionError("the text never reached the chat")
        val keyboard = waitFor(5_000) { true.takeIf { imeVisible() } } == true
        idle(600)
        shoot(run.name("typing"))
        click("docs.ask.send")
        waitFor(40_000) {
            val c = chat
            true.takeIf { c != null && c.isStreaming.value == false && !holding && c.uiMessages.value.any { it.role == "assistant" && it.content.contains("Undo takes") } }
        } ?: throw AssertionError("the message never finished")
        if (imeVisible()) hideKeyboard()
        android.util.Log.i("DocsP5", "${run.name(null)}: keyboard while typing $keyboard, panel ${bounds("docs.ask.panel")}, " +
            "grabber ${bounds("docs.ask.grabber")}, page ${bounds("office.editor.page")}, done ${bounds("office.editor.done")}, " +
            "ask ${bounds("office.editor.topDraft")}, more ${bounds("office.editor.more")}, share ${bounds("office.editor.share")}")
        if (run.wide) {
            shoot(run.name("edited"))
            return
        }
        shoot(run.name("collapsed"))
        // The screen's own Back closes the panel and gives the page its keyboard back (R7 fix 1).
        onActivity { it.onBackPressedDispatcher.onBackPressed() }
        waitFor(5_000) { true.takeIf { node("docs.ask.panel") == null } } ?: throw AssertionError("Back left the panel")
        val back = waitFor(5_000) { true.takeIf { imeVisible() } } == true
        android.util.Log.i("DocsP5", "${run.name(null)}: keyboard after Back $back, ask ${bounds("office.editor.draft")}")
        shoot(run.name("back"))
        hideKeyboard()
    }

    private companion object {
        const val MESSAGE = "Add next steps at the end"
        val DOCUMENT = listOf(
            "# Team offsite plan",
            "We meet in Lisbon from 12 to 14 March. Everyone flies in on the Wednesday evening and the sessions start on Thursday at nine.",
            "## Goals",
            "Agree on the roadmap for the next two quarters, and decide which of the three pilot projects we keep.",
            "Spend real time together: one long walk, one shared dinner, no laptops after six.",
            "## Schedule",
            "Thursday morning is the roadmap. Thursday afternoon is the pilot reviews, twenty minutes each with questions after.",
            "Friday morning is open space. Friday afternoon we write down the decisions and who owns each one.",
            "## Budget",
            "Flights and hotel come from the travel budget. Meals and the venue come from the team budget, about 4,000 euros.",
            "## Open questions",
            "Who books the venue? Do we invite the design partners for the Friday?",
        ).joinToString("\n\n")
    }
}
