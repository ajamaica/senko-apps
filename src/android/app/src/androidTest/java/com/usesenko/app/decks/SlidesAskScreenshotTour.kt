package com.usesenko.app.decks

import android.accessibilityservice.AccessibilityService
import android.graphics.Bitmap
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.decks.ask.ScriptedSlidesImageGenerator
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Ask Senko's screenshots on the shared chat panel (Ask plan Task 13; phase 3 Task 8). Runs only with `-e slidesTour ask`.
 * Files `ask-android-<phone-light|tablet-dark>-<surface>.png` in files/slides-shots; the window, density and theme are put
 * back. The phone shows its six-control bar with ⋯ open (Share and Play inside), then the panel at half from the canvas
 * menu and collapsed after Senko's edit; the tablet shows the side panel with the keyboard up, the canvas still in view.
 */
@RunWith(AndroidJUnit4::class)
class SlidesAskScreenshotTour {
    @get:Rule val rule = createAndroidComposeRule<DeckActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val shots get() = File(context.filesDir, "slides-shots")
    private val model get() = DeckModel.get(rule.activity.application)
    private val created = mutableListOf<DeckModel.Project>()
    private var themeMode = 0
    private val asked get() = InstrumentationRegistry.getArguments().getString("slidesTour") == "ask" || p3 != null
    /** Phase 3's shot pass: `-e p3 <phone|tablet|fold>:<suffix>`; the host sets the window, font scale and locale. */
    private val p3: String? get() = InstrumentationRegistry.getArguments().getString("p3")

    @Before fun setUp() {
        assumeTrue("screenshot tour: run with -e slidesTour ask (or -e p3 layout:suffix)", asked)
        shots.mkdirs()
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
    }

    @After fun tearDown() {
        if (!asked) return
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        com.usesenko.app.office.editor.resetWindow()
        closeDeck()
        model.askRunnerOverride = null
        model.askImagesOverride = null
        val chats = (context.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull
        created.forEach { project ->
            runCatching { model.office { officeDelete(project) } }
            // The tour's chats go with their decks.
            if (chats != null) kotlinx.coroutines.runBlocking {
                while (true) {
                    val row = chats.newestSessionForDocument("slides", project.id) ?: break
                    chats.deleteSession(row.id)
                    instrumentation.runOnMainSync { com.usesenko.app.ui.chat.ChatViewModelStore.release(row.id) }
                }
            }
        }
    }

    private fun exists(tag: String) = rule.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun node(tag: String) = rule.onNodeWithTag(tag, useUnmergedTree = true)
    private val chat get() = model.askPanel.session?.vm?.value

    private fun closeDeck() {
        rule.waitUntil(20_000) { !model.busy }
        if (model.opened) { rule.runOnUiThread { model.back() }; rule.waitUntil(20_000) { !model.busy && !model.opened } }
    }

    private fun shoot(name: String, folder: File = shots) {
        rule.waitForIdle()
        Thread.sleep(800)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun imeVisible(): Boolean {
        var shown = false
        rule.runOnUiThread {
            shown = ViewCompat.getRootWindowInsets(rule.activity.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true
        }
        return shown
    }

    private fun variant(stem: String, size: String, density: Int, theme: Int, tablet: Boolean) {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, theme).commit()
        com.usesenko.app.office.editor.shell("wm size $size")
        com.usesenko.app.office.editor.shell("wm density $density")
        rule.activityRule.scenario.recreate()
        rule.waitForIdle()
        Thread.sleep(1_500)
        closeDeck()
        val project = model.office { officeCreate() }
        created += project
        rule.runOnUiThread { model.openID(project.id) }
        rule.waitUntil(20_000) { exists("slides.editor.title") }
        model.askImagesOverride = ScriptedSlidesImageGenerator()
        model.askRunnerOverride = ScriptedEditorTurns(defaultName = SlidesAsk.TOOL_NAME, turns = listOf(
            ScriptedEditorTurns.Turn(tool = JSONObject().put("prompt", "A mountain at dawn"), name = SlidesAsk.IMAGE_TOOL_NAME),
            ScriptedEditorTurns.Turn("I added a picture of a mountain behind the title."),
        ), delayMs = 40)
        if (tablet) {
            rule.waitUntil(10_000) { exists("slides.ribbon.asksenko") }
            rule.onNodeWithTag("slides.ribbon.asksenko").performClick()
        } else {
            // The phone bar (Done · Undo · + · Aa · Ask · ⋯) with ⋯ open: Play and Share live inside it below 480 dp.
            rule.onNodeWithTag("slides.editor.more").performClick()
            rule.waitUntil(10_000) { exists("slides.editor.play") && exists("slides.editor.share") }
            shoot("$stem-topbar-more")
            instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
            rule.waitUntil(10_000) { !exists("slides.editor.play") }
            val node = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode()
            rule.onNodeWithTag("slides.canvas.slide").performTouchInput { longClick(Offset(node.size.width * 0.5f, node.size.height * 0.33f)) }
            rule.waitUntil(10_000) { exists("slides.menu.asksenko") }
            rule.onNodeWithTag("slides.menu.asksenko").performClick()
        }
        rule.waitUntil(10_000) { exists("slides.ask.panel") }
        rule.waitUntil(20_000) { exists("slides.ask.field") && chat != null }
        if (!tablet) shoot("$stem-panel-half")
        node("slides.ask.field").performClick()
        node("slides.ask.field").performTextInput("Put a picture of a mountain behind the title")
        rule.waitUntil(10_000) { imeVisible() }
        if (tablet) {
            // The side panel with the keyboard up leaves the canvas in view, beside it.
            shoot("$stem-panel-keyboard")
            val canvas = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode().boundsInWindow
            val panel = node("slides.ask.panel").fetchSemanticsNode().boundsInWindow
            android.util.Log.i("SlidesAskTour", "keyboard up: slide $canvas, panel $panel")
            assertTrue("the slide stays visible beside the panel: $canvas $panel", canvas.height > 0f && canvas.width > 0f && canvas.right <= panel.left + 1f)
        }
        node("slides.ask.send").performClick()
        rule.waitUntil(30_000) { chat?.isStreaming?.value == false && !model.busy && !model.askHolding && model.askPanel.host?.canUndo == true }
        shoot(if (tablet) "$stem-panel-done" else "$stem-panel-collapsed")
        if (!tablet) {
            node("slides.ask.expand").performClick()
            rule.waitUntil(10_000) { exists("slides.ask.undo") }
            shoot("$stem-panel-done")
        }
        rule.runOnUiThread { model.closeAsk() }
    }

    /**
     * Phase 3 Task 11: `android-slides-<layout>[-<state>][-<suffix>].png` in files/p3-shots. The phone takes half (from
     * the canvas menu, with the chip), typing, collapsed after Senko's edit and the expanded edit; a tablet or a fold
     * takes the side panel at open and after the edit. The edit is a "Senko" text box near the slide's top left.
     */
    @Test fun p3ShotPass() {
        val arg = p3
        assumeTrue("run with -e p3 <layout>:<suffix>", arg != null)
        val layout = arg!!.substringBefore(":")
        val suffix = arg.substringAfter(":", "")
        val folder = File(context.filesDir, "p3-shots").apply { mkdirs() }
        fun name(state: String?) = listOf("android-slides", layout, state, suffix).filter { !it.isNullOrEmpty() }.joinToString("-")
        fun bounds(tag: String) = runCatching { node(tag).fetchSemanticsNode().boundsInWindow }.getOrNull()
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (suffix.contains("dark")) 2 else 1).commit()
        rule.activityRule.scenario.recreate()
        rule.waitForIdle()
        Thread.sleep(1_500)
        closeDeck()
        val project = model.office { officeCreate() }
        created += project
        rule.runOnUiThread { model.openID(project.id) }
        rule.waitUntil(20_000) { exists("slides.editor.title") || exists("slides.editor.done") }
        // `followup`: the user types a follow-up while Senko answers, so the draft keeps the keyboard through the edit.
        val followUp = suffix.contains("followup")
        model.askRunnerOverride = ScriptedEditorTurns(defaultName = SlidesAsk.TOOL_NAME, turns = listOf(
            ScriptedEditorTurns.Turn(
                text = if (followUp) "Let me look at the slide first and find a good spot near the top for the new box. " else "",
                tool = JSONObject().put("action", "edit")
                    .put("commands", """[{"id":"insert.textBox","params":{"text":"Senko","rect":[80,80,320,60]}}]"""),
            ),
            ScriptedEditorTurns.Turn("I added a Senko text box near the top of the slide."),
        ), delayMs = if (followUp) 250 else 40)
        val wide = layout != "phone"
        if (wide) {
            rule.waitUntil(10_000) { exists("slides.ribbon.asksenko") || exists("slides.ask") }
            rule.onNodeWithTag(if (exists("slides.ribbon.asksenko")) "slides.ribbon.asksenko" else "slides.ask").performClick()
        } else {
            val slide = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode()
            rule.onNodeWithTag("slides.canvas.slide").performTouchInput { longClick(Offset(slide.size.width * 0.5f, slide.size.height * 0.33f)) }
            rule.waitUntil(10_000) { exists("slides.menu.asksenko") }
            rule.onNodeWithTag("slides.menu.asksenko").performClick()
        }
        rule.waitUntil(10_000) { exists("slides.ask.panel") }
        rule.waitUntil(20_000) { exists("slides.ask.field") && chat != null }
        shoot(name(if (wide) "open" else "half"), folder)
        node("slides.ask.field").performClick()
        node("slides.ask.field").performTextInput("Add a Senko text box at the top")
        rule.waitUntil(10_000) { imeVisible() }
        if (!wide) shoot(name("typing"), folder)
        node("slides.ask.send").performClick()
        if (followUp) {
            rule.waitUntil(10_000) { chat?.isStreaming?.value == true && chat?.inputText?.value?.isEmpty() == true }
            node("slides.ask.field").performTextInput("and make it red")
        }
        rule.waitUntil(30_000) { chat?.isStreaming?.value == false && !model.busy && !model.askHolding && model.askPanel.host?.canUndo == true }
        Thread.sleep(1_000)
        android.util.Log.i("SlidesP3", "${name(null)}: ime ${imeVisible()}, canvas ${bounds("slides.canvas")}, slide ${bounds("slides.canvas.slide")}, panel ${bounds("slides.ask.panel")}")
        if (wide) {
            shoot(name(null), folder)
        } else {
            shoot(name("collapsed"), folder)
            node("slides.ask.expand").performClick()
            rule.waitUntil(10_000) { exists("slides.ask.undo") }
            shoot(name("edited"), folder)
        }
        rule.runOnUiThread { model.closeAsk() }
    }

    @Test fun askSenkoTour() {
        variant("ask-android-phone-light", "1080x2400", 420, theme = 1, tablet = false)
        variant("ask-android-tablet-dark", "2560x1600", 320, theme = 2, tablet = true)
    }
}
