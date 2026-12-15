package com.usesenko.app.media

import android.app.Application
import android.graphics.Bitmap
import android.os.SystemClock
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.SenkoApp
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ask.ImagesAsk
import com.usesenko.app.images.ask.ScriptedImagesPictureGenerator
import com.usesenko.app.images.ui.ImagesActivity
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.videos.VideosActivity
import com.usesenko.app.videos.VideosModel
import com.usesenko.app.videos.ask.VideosAsk
import com.usesenko.app.videos.videoFixture
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * Phase 4 Task 10: Ask Senko's screenshots in Photos and Videos on the real activities and the shared chat panel. Runs only
 * with `-e p4 <photos|videos>:<layout>:<suffix>`; the host sets the window, posture, font scale and locale, the suffix's
 * `dark` picks the theme (put back after). Files `android-<app>-<layout>-<state>-<suffix>.png` in files/p4-shots.
 *
 * - `phone` / `landscape`: half (Photos from the Move bar with the selection's chip, Videos from the header), typing,
 *   collapsed after Senko's edit (Videos: Play whole above the sheet), full.
 * - `tablet` / `fold`: the side or beyond-hinge panel at open and after the edit; the editor stays beside it.
 * Videos opens through the chat-list intent (`VideosActivity.intent(ctx, id)`) and the shot logs the title it shows.
 */
@RunWith(AndroidJUnit4::class)
class MediaAskScreenshotPass {
    @get:Rule val compose = createEmptyComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val arg: String? get() = InstrumentationRegistry.getArguments().getString("p4")
    private val folder get() = File(app.filesDir, "p4-shots").apply { mkdirs() }
    private var themeMode = 0
    private val photos = mutableListOf<UUID>()
    private val videos = mutableListOf<File>()

    @Before fun setUp() {
        assumeTrue("run with -e p4 <photos|videos>:<layout>:<suffix>", arg != null)
        themeMode = getAppearancePrefs(app).getInt(KEY_THEME_MODE, 0)
        val senko = app as SenkoApp
        val deadline = SystemClock.uptimeMillis() + 30_000
        while ((senko.chatRepositoryOrNull == null || senko.providerRepositoryOrNull == null) && SystemClock.uptimeMillis() < deadline) Thread.sleep(50)
    }

    @After fun tearDown() {
        if (arg == null) return
        getAppearancePrefs(app).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        val images = ImagesModel.get(app)
        images.askProviderOverride = null; images.askPicturesOverride = null
        val chats = (app as SenkoApp).chatRepositoryOrNull
        fun dropChats(kind: String, id: String) {
            if (chats != null) runBlocking {
                while (true) {
                    val row = chats.newestSessionForDocument(kind, id) ?: break
                    chats.deleteSession(row.id)
                    instrumentation.runOnMainSync { ChatViewModelStore.release(row.id) }
                }
            }
        }
        photos.forEach { id -> File(ImagesModel.defaultRoot(app), "$id.pcraft").delete(); dropChats("photos", id.toString()) }
        videos.forEach { root -> root.deleteRecursively(); dropChats("videos", root.name) }
    }

    // Helpers

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }
    private fun waitFor(seconds: Double, what: String, done: () -> Boolean) {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!done()) {
            check(SystemClock.uptimeMillis() < deadline) { "timed out: $what" }
            compose.waitForIdle(); Thread.sleep(50)
        }
    }
    private fun exists(tag: String) = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun node(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true)
    private fun bounds(tag: String): Rect? = runCatching { node(tag).fetchSemanticsNode().boundsInWindow }.getOrNull()
    private fun settle() { compose.waitForIdle(); Thread.sleep(900); compose.waitForIdle() }
    private fun shoot(name: String) {
        settle()
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
    private fun imeVisible(scenario: ActivityScenario<*>): Boolean {
        var shown = false
        scenario.onActivity { shown = ViewCompat.getRootWindowInsets(it.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true }
        return shown
    }
    private fun hideKeyboard(scenario: ActivityScenario<*>) {
        scenario.onActivity { ViewCompat.getWindowInsetsController(it.window.decorView)?.hide(WindowInsetsCompat.Type.ime()) }
        waitFor(10.0, "keyboard hidden") { !imeVisible(scenario) }
    }

    private data class Run(val app: String, val layout: String, val suffix: String) {
        val wide get() = layout == "tablet" || layout == "fold"
        fun name(state: String?) = listOf("android-$app", layout, state, suffix).filter { !it.isNullOrEmpty() }.joinToString("-")
    }
    private fun run(): Run {
        val parts = arg!!.split(":")
        val run = Run(parts[0], parts.getOrElse(1) { "phone" }, parts.getOrElse(2) { "" })
        getAppearancePrefs(app).edit().putInt(KEY_THEME_MODE, if (run.suffix.contains("dark")) 2 else 1).commit()
        return run
    }

    /** The common walk once the panel's chat is ready: typing, Senko's edit, then collapsed and full (phone) or done (wide). */
    private fun walk(run: Run, prefix: String, scenario: ActivityScenario<*>, chat: () -> ChatViewModel?, settled: () -> Boolean, message: String, reply: String, collapsed: () -> Unit = {}, log: () -> String) {
        shoot(run.name(if (run.wide) "open" else "half"))
        node("$prefix.field").performClick()
        node("$prefix.field").performTextInput(message)
        waitFor(10.0, "keyboard") { imeVisible(scenario) }
        shoot(run.name("typing"))
        node("$prefix.send").performClick()
        waitFor(40.0, "Senko's reply") {
            val c = chat()
            c != null && c.isStreaming.value == false && settled() && c.uiMessages.value.any { it.role == "assistant" && it.content.contains(reply) }
        }
        if (imeVisible(scenario)) hideKeyboard(scenario)
        android.util.Log.i("MediaP4", "${run.name(null)}: ${log()}, panel ${bounds("$prefix.panel")}, header ${bounds("$prefix.header")}, context ${bounds("$prefix.context")}, transcript ${bounds("$prefix.transcript")}, composer ${bounds("$prefix.composer")}")
        if (run.wide) { shoot(run.name(null)); return }
        shoot(run.name("collapsed"))
        collapsed()
        if (exists("$prefix.expand")) {
            node("$prefix.expand").performClick()
            settle()
            if (exists("$prefix.expand")) node("$prefix.expand").performClick()
            shoot(run.name("full"))
        }
    }

    @Test fun photos() {
        val run = run()
        assumeTrue(run.app == "photos")
        val images = ImagesModel.get(app)
        images.submit {}.get()
        if (images.state.value.project != null) { images.library(); images.submit {}.get() }
        images.create("Lake at dawn", 1200, 800, "white"); images.submit {}.get()
        images.run("layer.new.layer"); images.submit {}.get()
        images.run("edit.fill", JSONObject().put("color", "#2f6f8f")); images.submit {}.get()
        val id = checkNotNull(images.state.value.project).id
        photos += id
        images.library(); images.submit {}.get()
        images.askProviderOverride = ScriptedEditorChatProvider(ScriptedEditorTurns(listOf(
            ScriptedEditorTurns.Turn(tool = JSONObject().put("prompt", "A sun low over the lake").put("mode", if (run.wide) "new" else "selection"), name = ImagesAsk.PICTURE_TOOL_NAME),
            ScriptedEditorTurns.Turn(PHOTOS_REPLY),
        ), delayMs = 60, defaultName = ImagesAsk.TOOL_NAME), "Photos")
        images.askPicturesOverride = ScriptedImagesPictureGenerator()
        ActivityScenario.launch<ImagesActivity>(ImagesActivity.intent(app, id)).use { scenario ->
            waitFor(30.0, "the image opens") { images.state.value.project?.id == id && !images.state.value.busy }
            settle()
            shoot(run.name("editor"))
            if (run.wide) {
                node("images.ask").performClick()
            } else {
                images.run("select.rect", JSONObject().put("x", 420).put("y", 160).put("width", 360).put("height", 240)); images.submit {}.get()
                settle()
                node("images.tool.move").performScrollTo().performClick()
                waitFor(10.0, "the Move bar") { exists("images.move.ask") }
                node("images.move.ask").performClick()
            }
            waitFor(20.0, "the panel's chat") { exists("images.ask.field") && images.askPanel.session?.vm?.value != null }
            walk(run, "images.ask", scenario, { main { images.askPanel.session?.vm?.value } },
                { !images.state.value.busy && !images.askHolding }, "Paint a low sun into the selection", PHOTOS_REPLY) {
                "canvas ${bounds("images.canvas")}"
            }
            main { images.closeAsk() }
            images.submit {}.get()
            main { images.library() }; images.submit {}.get()
        }
    }

    @Test fun videos() {
        val run = run()
        assumeTrue(run.app == "videos")
        val root = videoFixture(app, "Lakeside trip", 12, width = 1280, height = 720, matteSeconds = 6)
        videos += root
        ActivityScenario.launch<VideosActivity>(VideosActivity.intent(app, UUID.fromString(root.name))).use { scenario ->
            var model: VideosModel? = null
            scenario.onActivity { model = ViewModelProvider(it)[VideosModel::class.java] }
            val v = model!!
            waitFor(30.0, "the project opens") { v.open && v.projectID?.toString() == root.name && !v.busy }
            val matte = main { v.sequence.optJSONArray("video")!!.optJSONObject(0).optJSONArray("items")!!.optJSONObject(0).optLong("clip") }
            v.askProviderOverride = ScriptedEditorChatProvider(ScriptedEditorTurns(listOf(
                ScriptedEditorTurns.Turn(tool = JSONObject().put("action", "edit").put("commands",
                    JSONArray().put(JSONObject().put("id", "sequence.applyVideoTransition").put("params", JSONObject().put("clip", matte).put("edge", "in"))).toString())),
                ScriptedEditorTurns.Turn(VIDEOS_REPLY),
            ), delayMs = 60, defaultName = VideosAsk.TOOL_NAME), "Videos") // l10n-ok: the test model's name
            settle()
            shoot(run.name("editor"))
            node("videos.ask").performClick()
            waitFor(20.0, "the panel's chat") { exists("videos.ask.field") && v.askPanel.session?.vm?.value != null }
            walk(run, "videos.ask", scenario, { main { v.askPanel.session?.vm?.value } }, { !v.busy && !v.askHolding }, "Fade in the first clip", VIDEOS_REPLY, collapsed = {
                // Collapsed after Senko's edit: Play whole and tappable above the sheet (the transport stays in reach).
                val play = bounds("videos.transport.play"); val panel = bounds("videos.ask.panel")
                assertTrue("Play above the collapsed sheet: $play $panel", play != null && panel != null && play.bottom <= panel.top + 1f)
                node("videos.transport.play").assertIsDisplayed().assertHasClickAction()
            }) {
                "title '${main { v.projectTitle }}', play ${bounds("videos.transport.play")}, monitor ${bounds("videos.monitor")}"
            }
            main { v.closeAsk() }
            waitFor(20.0, "Ask lets go") { !v.busy && !v.askHolding }
            main { v.close() }
            waitFor(20.0, "closed") { !v.open && !v.busy }
        }
    }

    private companion object {
        const val PHOTOS_REPLY = "I painted a low sun over the lake as a new layer."
        const val VIDEOS_REPLY = "I added a fade in at the start of the first clip."
    }
}
