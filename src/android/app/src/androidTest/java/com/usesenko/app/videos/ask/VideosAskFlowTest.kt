package com.usesenko.app.videos.ask

import android.app.Application
import android.os.SystemClock
import android.view.View
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.sandbox.offload.VideosOffloadHandler
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.videos.VideoProject
import com.usesenko.app.videos.VideoTitleModel
import com.usesenko.app.videos.VideosLayout
import com.usesenko.app.videos.VideosLayoutMode
import com.usesenko.app.videos.VideosModel
import com.usesenko.app.videos.VideosScreen
import com.usesenko.app.videos.mediaName
import com.usesenko.app.videos.objects
import com.usesenko.app.videos.videoFixture
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.MessageDigest
import java.util.UUID

/**
 * Ask Senko in Videos on the real engine and the shared chat panel (phase 4 Task 9; spec §4, §7), through the real
 * VideosScreen on the "Transport fixture" (1280×720 at 24 fps, a 6 s matte on V1 under a 2 s title, playhead at 12). The chat
 * runs on scripted turns (VideosModel.askProviderOverride → ScriptedEditorChatProvider), as the DEBUG `videosAskFake` extra
 * does: a fade into the matte, then its answer. The header's mark, the context bar's last chip and the clip menu's own row
 * open `videos.ask.panel` at half with the right chip; one message is one "Senko edit" History row with the Senko mark,
 * which the panel's Undo takes back, and the sheet collapses while Senko edits; Done, Back and the app going to the
 * background stop a running message; the transport stays live and above the collapsed sheet while Senko works (portrait,
 * and with `wm size` landscape, the plan's "Videos landscape" decision: the docked card is gone); the panel keeps its chat
 * across wide ↔ compact and on tabletop is the shared sheet; a chat-list row opens the project with the panel; the chat's own
 * senko-videos run lands in the message's one step, another chat's is refused busy (R9). Run on a phone window
 * (`wm size 1080x2400`, `wm density 420`); the landscape tests run with `wm size 2400x1080` and are skipped otherwise.
 * iOS twin: SenkoUITests/VideosUITests.swift's Ask tests and SenkoTests/Videos/VideosAskPanelTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideosAskFlowTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private lateinit var view: View
    private val roots = mutableListOf<File>()
    private var savedActive: String? = null
    private val density get() = instrumentation.targetContext.resources.displayMetrics.density

    @Before fun setUp() {
        savedActive = ChatViewModelStore.activeSessionId
        val senko = app as SenkoApp
        compose.waitUntil(30_000) { senko.chatRepositoryOrNull != null && senko.providerRepositoryOrNull != null }
    }

    @After fun tearDown() {
        main { VideosLayout.wideMinWidthOverride = null; VideosLayout.debugTabletopAnyWindow = false }
        if (::model.isInitialized) {
            main { model.dropAsk(); model.playback.stop(); model.cancelExport() }
            waitFor(30.0) { !model.busy && !model.askHolding }
            main { model.close() }
            waitFor(20.0) { !model.open && !model.busy }
            main { model.askProviderOverride = null; store.clear() }
        }
        // The projects' chats go too (the first send made a row for each).
        val chats = (app as SenkoApp).chatRepositoryOrNull
        if (chats != null) runBlocking {
            for (folder in roots) while (true) {
                val row = chats.newestSessionForDocument("videos", folder.name) ?: break
                chats.deleteSession(row.id)
                instrumentation.runOnMainSync { ChatViewModelStore.release(row.id) }
            }
        }
        roots.forEach { it.deleteRecursively() }
        ChatViewModelStore.setActiveSession(savedActive)
    }

    // Helpers

    private fun <T> main(block: () -> T): T {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) return block()
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun waitFor(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!main(done)) {
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(20)
        }
        return true
    }

    /** Polls [done] on the test thread (it may read the semantics tree). */
    private fun poll(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (true) {
            compose.waitForIdle()
            if (runCatching(done).getOrDefault(false)) return true
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(50)
        }
    }

    private fun exists(tag: String) = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size
    private fun node(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true)
    private fun config(tag: String) = node(tag).fetchSemanticsNode().config
    private fun enabled(tag: String) = !config(tag).contains(SemanticsProperties.Disabled)
    private fun bounds(tag: String): Rect = node(tag).fetchSemanticsNode().boundsInRoot
    private fun dp(tag: String): Rect = bounds(tag).let { Rect(it.left / density, it.top / density, it.right / density, it.bottom / density) }
    private fun text(tag: String) = config(tag).getOrNull(SemanticsProperties.Text)?.joinToString { it.text }.orEmpty()
    /** [tag]'s spoken label and text, as TalkBack reads the merged node. */
    private fun label(tag: String) = compose.onNodeWithTag(tag).fetchSemanticsNode().config.let { c ->
        (c.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + c.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }).joinToString()
    }
    private fun editable(tag: String) = config(tag).getOrNull(SemanticsProperties.EditableText)?.text.orEmpty()
    /** The panel's chip reads [words]. */
    private fun chipReads(words: String) = compose.onAllNodes(hasText(words, substring = true) and hasAnyAncestor(hasTestTag("videos.ask.chip")),
        useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun imeUp() = main { androidx.core.view.ViewCompat.getRootWindowInsets(view)?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true }
    private fun back() { instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK); compose.waitForIdle() }
    private fun transitions() = compose.onAllNodes(SemanticsMatcher("a transition chip") { node ->
        node.config.getOrNull(SemanticsProperties.TestTag)?.startsWith("videos.timeline.transition.") == true
    }, useUnmergedTree = true).fetchSemanticsNodes().size
    private fun detent(): String? = config("videos.ask.grabber").getOrNull(SemanticsProperties.StateDescription)
    private val past: List<String> get() = main { model.snapshot.optJSONObject("history")?.optJSONArray("past") }
        .let { a -> if (a == null) emptyList() else List(a.length()) { a.optString(it) } }

    private val chat: ChatViewModel? get() = main { model.askPanel.session?.vm?.value }
    private val answering: Boolean get() = chat?.isStreaming?.value == true

    private val matte: Long get() = main { model.sequence.optJSONArray("video")!!.optJSONObject(0).optJSONArray("items")!!.optJSONObject(0).optLong("clip") }
    private val title: Long get() = main {
        model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }.first { VideoTitleModel.firstTitle(it) != null }.optLong("clip")
    }

    private fun fadeCall(edge: String = "in") = JSONObject().put("action", "edit").put("commands",
        JSONArray().put(JSONObject().put("id", "sequence.applyVideoTransition").put("params", JSONObject().put("clip", matte).put("edge", edge))).toString())
    private fun fade(edge: String = "in", gate: CompletableDeferred<Unit>? = null, text: String = "") =
        ScriptedEditorTurns.Turn(text, fadeCall(edge), gate = gate)
    private fun say(text: String) = ScriptedEditorTurns.Turn(text)
    private val wait = ScriptedEditorTurns.Turn(waitForever = true)

    /** The panel's chat answers from these turns (set before the panel first opens: its chat takes the model once). */
    private fun script(vararg turns: ScriptedEditorTurns.Turn, delayMs: Long = 30) {
        val provider = ScriptedEditorChatProvider(ScriptedEditorTurns(turns.toList(), delayMs, VideosAsk.TOOL_NAME), "Videos")
        main { model.askProviderOverride = provider }
    }

    /** A fresh fixture, its folder kept for the teardown. */
    private fun fixture(name: String = "Transport fixture"): File =
        videoFixture(app, name, 12, width = 1280, height = 720, matteSeconds = 6).also { roots += it }

    /**
     * The fixture open in VideosScreen. [select]: the matte selected, else nothing; [inOut]: in and out marked at those
     * frames; [turns]: the chat's script (a fade, then its answer), made once the fixture is open. The window is edge to edge, as VideosActivity's.
     */
    private fun launch(select: Boolean = false, inOut: Pair<Long, Long>? = null,
                       turns: () -> List<ScriptedEditorTurns.Turn> = { listOf(fade(), say("I added a fade at the start.")) }) {
        root = fixture()
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        script(*turns().toTypedArray())
        main { model.run("timeline.select", JSONObject().put("clips", if (select) JSONArray().put(matte) else JSONArray())) }
        assertTrue(waitFor(10.0) { !model.busy })
        if (inOut != null) {
            val tpf = main { model.ticksPerFrame }
            main { model.run("markers.markIn", JSONObject().put("time", inOut.first * tpf).put("target", "program")) }
            assertTrue(waitFor(10.0) { !model.busy })
            main { model.run("markers.markOut", JSONObject().put("time", inOut.second * tpf).put("target", "program")) }
            assertTrue(waitFor(10.0) { !model.busy })
        }
        compose.runOnUiThread { compose.activity.enableEdgeToEdge() }
        compose.setContent {
            view = LocalView.current
            SenkoTheme(darkTheme = false) { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } }
        }
        compose.waitForIdle()
        assertTrue("idle", waitFor(20.0) { !model.busy })
        Thread.sleep(300)
    }

    private fun hideKeyboard() {
        main { androidx.core.view.WindowCompat.getInsetsController(compose.activity.window, view).hide(androidx.core.view.WindowInsetsCompat.Type.ime()) }
        poll(5.0) { !imeUp() }
        Thread.sleep(300)
    }

    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        instrumentation.uiAutomation.executeShellCommand("screencap -p /data/local/tmp/videos-$name.png").close()
        Thread.sleep(1200)
    }

    /** The panel's chat is ready: open, attached and running on the script. */
    private fun waitForChat() = assertTrue("the panel's chat", poll(20.0) {
        exists("videos.ask.field") == 1 && chat != null && main { model.askPanel.session?.isOpen?.value == true }
    })

    /** The header's Ask Senko ("Ask Senko", the Senko mark) opens the panel. */
    private fun openFromHeader() {
        assertTrue("Ask Senko is in the header", poll(10.0) { exists("videos.ask") == 1 && enabled("videos.ask") })
        assertTrue("Ask Senko: ${label("videos.ask")}", label("videos.ask").contains("Ask Senko"))
        node("videos.ask").performClick()
        assertTrue("the panel opens", poll(10.0) { exists("videos.ask.panel") == 1 })
        waitForChat()
    }

    /** Types [words] into the panel's field and sends them. */
    private fun send(words: String) {
        node("videos.ask.field").performTextInput(words)
        assertTrue(poll(5.0) { chat?.inputText?.value == words })
        assertTrue("Send is on", poll(5.0) { enabled("videos.ask.send") })
        // Its click action, not a tap: in a short landscape window the test activity pans for the keyboard, which can cover Send.
        node("videos.ask.send").performSemanticsAction(SemanticsActions.OnClick)
    }

    /** Sends [words] and waits for the reply and the squash. */
    private fun askAndWait(words: String) {
        val replies = chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0
        send(words)
        assertTrue("the reply", waitFor(40.0) {
            !answering && !model.busy && !model.askHolding && (chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0) > replies
        })
        compose.waitForIdle()
    }

    private fun expand() {
        if (exists("videos.ask.expand") == 1) node("videos.ask.expand").performClick()
        compose.waitForIdle()
    }

    private val wide get() = main { model.layoutMode } == VideosLayoutMode.WIDE

    /** History's labels in order (⋯ › History on a phone, the inspector's History tab on wide), each with whether its row
     *  shows the Senko mark; the sheet closes. */
    private fun history(): List<Pair<String, Boolean>> {
        if (wide) node("videos.inspector.tab.history").performClick()
        else {
            assertTrue("⋯ enabled", poll(15.0) { enabled("videos.more") })
            node("videos.more").performClick()
            assertTrue("History in ⋯", poll(5.0) { exists("videos.menu.history") == 1 })
            node("videos.menu.history").performClick()
        }
        assertTrue("History's base row", poll(5.0) { exists("videos.history.row.0") == 1 })
        val rows = mutableListOf<Pair<String, Boolean>>()
        var index = 0
        while (exists("videos.history.row.$index") == 1) {
            val row = compose.onNodeWithTag("videos.history.row.$index").fetchSemanticsNode()
            val mark = exists("videos.history.row.$index.senko") == 1
            rows += (row.config.getOrNull(SemanticsProperties.Text)?.joinToString { it.text }.orEmpty()) to mark
            index++
        }
        if (!wide) {
            node("videos.history.done").performClick()
            assertTrue(poll(5.0) { exists("videos.history.row.0") == 0 })
        }
        return rows
    }

    /** Play, the playhead head and the ruler above the panel's sheet and in reach ([state] names the moment). */
    private fun assertTransportAboveTheSheet(state: String) {
        val panel = dp("videos.ask.panel"); val play = dp("videos.transport.play")
        assertTrue("$state: Play above the sheet: $play $panel", play.bottom <= panel.top + 1)
        assertTrue("$state: Play is a whole 48 dp target: $play", play.height >= 47.5f && play.width >= 47.5f)
        node("videos.transport.play").assertIsDisplayed()
        assertTrue("$state: Play enabled", enabled("videos.transport.play"))
    }

    private val landscape get() = instrumentation.targetContext.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE

    // The header, one step, the panel's Undo

    /**
     * The header's mark opens the panel at half, empty, the project and the playhead on its context line; a send adds a
     * fade while the sheet collapses; one "Senko edit" row with the mark; Done stays usable; the panel's Undo takes it back;
     * ✕ closes it, and reopened it shows the earlier messages. The chat screen's active chat is untouched.
     */
    @Test fun askSenkoEditsAndUndoes() {
        launch()
        assertEquals("the fixture has no transition", 0, transitions())
        openFromHeader()
        assertEquals("the panel opens at half", app.getString(R.string.editor_chat_half), detent())
        assertEquals("nothing selected: no chip", 0, exists("videos.ask.chip"))
        val context = main { model.askPanel.host?.state?.contextLine?.value }.orEmpty()
        assertTrue("the project and the playhead: $context", context.startsWith("Transport fixture · Whole sequence · "))
        assertTrue("the editor's bar stays above the sheet", bounds("videos.editor.done").bottom <= bounds("videos.ask.panel").top + 1)
        if (!wide) assertTrue("the sheet hangs over the tool strip", bounds("videos.ask.panel").bottom >= bounds("videos.toolStrip").bottom - 2)
        hideKeyboard(); shot("p4-ask-panel-compact")
        askAndWait("Add a fade")
        assertTrue("the fade is on the timeline: ${transitions()}", poll(10.0) { transitions() == 1 })
        assertEquals("the panel collapsed while Senko edited", app.getString(R.string.editor_chat_collapsed), detent())
        assertTrue("Done stays usable", enabled("videos.editor.done"))
        expand()
        assertTrue("Updated by Senko", poll(10.0) { exists("videos.ask.updated") == 1 && exists("videos.ask.undo") == 1 })
        shot("p4-ask-updated")
        // ✕ closes the panel; History shows Senko's one step last, with the mark.
        node("videos.ask.minimize").performClick()
        assertTrue("✕ closed the panel", poll(5.0) { exists("videos.ask.panel") == 0 })
        val rows = history()
        assertEquals("$rows", "Senko edit" to true, rows.last())
        assertEquals("one Senko step: $rows", 1, rows.count { it.first == "Senko edit" })
        assertTrue("only Senko's row has the mark: $rows", rows.dropLast(1).none { it.second })
        // The panel again: the earlier messages are there, and its Undo takes the whole message back.
        val host = main { model.askPanel.host }
        openFromHeader()
        assertSame("one host per project", host, main { model.askPanel.host })
        assertTrue("the earlier messages", (chat?.uiMessages?.value?.count { it.role == "user" } ?: 0) >= 1)
        expand()
        assertTrue(poll(5.0) { exists("videos.ask.undo") == 1 })
        node("videos.ask.undo").performClick()
        assertTrue("Undo took the fade back: ${transitions()}", poll(10.0) { transitions() == 0 })
        assertEquals("the chat screen's active chat is untouched", savedActive, ChatViewModelStore.activeSessionId)
        assertNull(main { model.error })
    }

    // Entry points

    /** The selected clip's Ask Senko: the context bar's last chip (it scrolls into view), or in wide and landscape, which
     *  have no context bar, the Clip list's row (`videos.clip.askSenko`, the same clip scope: wide's Properties, landscape's
     *  Clip sheet from the rail). Returns its tag. */
    private fun clipAskSenko(): String {
        val landscapeMode = main { model.layoutMode } == VideosLayoutMode.LANDSCAPE
        if (!wide && !landscapeMode) {
            assertTrue("Ask Senko is in the context bar", poll(10.0) { exists("videos.context.askSenko") == 1 })
            node("videos.context.askSenko").performScrollTo()
            return "videos.context.askSenko"
        }
        if (landscapeMode) node("videos.tool.clip").performClick() else node("videos.inspector.tab.properties").performClick()
        assertTrue("Ask Senko is in the clip's Properties", poll(10.0) { exists("videos.clip.askSenko") == 1 })
        node("videos.clip.askSenko").performScrollTo()
        return "videos.clip.askSenko"
    }

    /** The selected clip's context bar ends with Ask Senko (the mark): the panel's chip names the clip. Wide: its Properties. */
    @Test fun askFromContextBarScopesToClip() {
        launch(select = true)
        val ask = clipAskSenko()
        assertTrue("Ask Senko: ${label(ask)}", label(ask).contains("Ask Senko"))
        if (ask == "videos.context.askSenko") assertTrue("the bar's last item", bounds("videos.context.askSenko").left > bounds("videos.context.delete").left)
        node(ask).performClick()
        assertTrue(poll(10.0) { exists("videos.ask.panel") == 1 && exists("videos.ask.chip") == 1 })
        val name = main { model.timeline.clip(matte)!!.mediaName() }
        assertTrue("the chip names the clip $name", chipReads("Clip · $name"))
        shot("p4-ask-context-chip")
    }

    /** The clip menu's own last row opens the panel about its clip once the menu has gone (350 ms later); the panel let go
     *  before then cancels it, so it never opens over the next project. */
    @Test fun askFromClipMenuOpensAfterTheMenu() {
        launch()
        node("videos.timeline.clip.$matte").performTouchInput { longClick() }
        assertTrue("the clip's menu", poll(5.0) { exists("videos.menu.askSenko") == 1 })
        assertTrue("the menu's last row", bounds("videos.menu.askSenko").top > bounds("videos.menu.delete").top)
        node("videos.menu.askSenko").performClick()
        assertTrue("the menu goes first", poll(2.0) { exists("videos.menu.askSenko") == 0 })
        assertTrue("then the panel, about the clip", poll(5.0) { exists("videos.ask.panel") == 1 && exists("videos.ask.chip") == 1 })
        val name = main { model.timeline.clip(matte)!!.mediaName() }
        assertTrue("the chip names the clip $name", chipReads("Clip · $name"))
        main { model.dropAsk() }
        assertTrue(poll(5.0) { exists("videos.ask.panel") == 0 })
        node("videos.timeline.clip.$matte").performTouchInput { longClick() }
        assertTrue(poll(5.0) { exists("videos.menu.askSenko") == 1 })
        node("videos.menu.askSenko").performClick()
        main { model.dropAsk() }
        Thread.sleep(800)
        assertFalse("a dropped panel never opens late", main { model.askOpen || model.askPanel.host != null })
        assertEquals(0, exists("videos.ask.panel"))
    }

    /** In and out marked, nothing selected: the chip reads the range; its ✕ takes it away and the context line reads the
     *  whole sequence (nothing is deselected, the marks stay). */
    @Test fun askFromRangeShowsRangeChip() {
        launch(inOut = 24L to 72L)
        assertTrue("the in point is marked", poll(10.0) { exists("videos.timeline.in") == 1 })
        openFromHeader()
        assertTrue("the range's chip", poll(5.0) { exists("videos.ask.chip") == 1 })
        assertTrue("the chip reads the range", chipReads("In–Out · 0:01–0:03"))
        val narrowed = main { model.askPanel.host?.state?.contextLine?.value }.orEmpty()
        assertFalse("a chip narrows the message: $narrowed", narrowed.contains("Whole sequence"))
        node("videos.ask.chip.remove").performClick()
        assertTrue("the chip goes", poll(5.0) { exists("videos.ask.chip") == 0 })
        assertTrue("the message is about the whole sequence", poll(5.0) {
            main { model.askPanel.host?.state?.contextLine?.value }.orEmpty().startsWith("Transport fixture · Whole sequence · ")
        })
        assertEquals("the marks stay", 1, exists("videos.timeline.in"))
    }

    // Leaving mid-run

    /** Done while Senko works: the message stops, squashes into one step, the editor closes (no error), and the reopened
     *  project has the change saved. */
    @Test fun doneMidRunStopsAskAndCloses() {
        launch(turns = { listOf(fade(), wait) })
        openFromHeader()
        send("Add a fade")
        assertTrue("Senko's fade landed and holds the editor", poll(30.0) { main { model.askHolding } && transitions() == 1 })
        assertTrue("Done stays usable while Ask runs", enabled("videos.editor.done"))
        node("videos.editor.done").performClick()
        assertTrue("the editor closed", waitFor(30.0) { !model.open && !model.busy })
        assertNull("no error", main { model.error })
        assertNull("the panel went with the editor", main { model.askPanel.host })
        assertTrue("the library", poll(10.0) { exists("videos.project.Transport fixture") >= 1 })
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(waitFor(30.0) { model.open && !model.busy })
        assertTrue("the fade was saved", poll(10.0) { transitions() == 1 })
    }

    /** Back while Senko works: the panel closes and the message stops first (what it did is one step); Back is never
     *  swallowed while Ask holds the editor, and the next Back leaves the project. */
    @Test fun backMidRunStopsAskAndClosesThePanel() {
        launch(turns = { listOf(fade(), wait) })
        openFromHeader()
        val before = past
        send("Add a fade")
        assertTrue("Senko's fade landed and holds the editor", poll(30.0) { main { model.askHolding } && transitions() == 1 })
        hideKeyboard()
        back()
        assertTrue("Back closed the panel", poll(5.0) { exists("videos.ask.panel") == 0 })
        assertTrue("it lets go of the editor", waitFor(30.0) { !model.askHolding && !model.busy && !answering })
        assertTrue("the editor stays", main { model.open })
        assertEquals("one Senko step", before + VideosAsk.EDIT_LABEL, past)
        back()
        assertTrue("the next Back leaves the project", waitFor(20.0) { !model.open })
        assertNull(main { model.error })
    }

    /** The app going to the background mid-message (spec §4.2, R9): the message stops, squashes into one saved step and
     *  lets go; the host stays, so the reopened panel shows Undo. */
    @Test fun backgroundingStopsAskSquashesAndSaves() {
        launch(turns = { listOf(fade(), wait) })
        openFromHeader()
        val before = past
        send("Add a fade")
        assertTrue("Senko's fade landed and holds the editor", poll(30.0) { main { model.askHolding } && transitions() == 1 })
        val process = ProcessLifecycleOwner.get().lifecycle as LifecycleRegistry
        instrumentation.runOnMainSync { process.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE); process.handleLifecycleEvent(Lifecycle.Event.ON_STOP) }
        try {
            assertTrue(waitFor(30.0) { !model.askHolding && !model.busy && !answering })
            assertFalse("the panel closed with its chat", main { model.askOpen })
            assertEquals(before + VideosAsk.EDIT_LABEL, past)
            assertFalse("saved", main { model.snapshot.optJSONObject("project")!!.optBoolean("dirty") })
        } finally {
            instrumentation.runOnMainSync { process.handleLifecycleEvent(Lifecycle.Event.ON_START); process.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
        }
        val host = main { model.askPanel.host }
        assertNotNull("the host stays for the reopened panel", host)
        openFromHeader()
        assertSame(host, main { model.askPanel.host })
        assertEquals(EditorPanelUndo.Available, main { host!!.state.undo.value })
    }

    // The editor held: the transport stays live and in reach

    /**
     * While Senko works the transport stays live: Senko's first step collapses the sheet, which leaves Play, the ruler and
     * the playhead head above it; the head scrubs and Play plays; Senko's second step stops playback before the end. Clip
     * taps and Undo wait. iOS twin: testTransportStaysLiveDuringAsk.
     */
    @Test fun transportStaysLiveDuringAsk() = transportStaysLive("portrait")

    /** The same on a landscape phone (`wm size 2400x1080`): the collapsed sheet over the workspace's foot, the monitor
     *  making room so the transport stays above it. iOS twin: testTransportStaysLiveDuringAskInLandscape. */
    @Test fun transportStaysLiveDuringAskInLandscape() {
        assumeTrue("a landscape window (wm size 2400x1080)", landscape)
        transportStaysLive("landscape")
    }

    private fun transportStaysLive(name: String) {
        val gate = CompletableDeferred<Unit>()
        launch(turns = { listOf(fade("in", text = "Adding a fade. "), fade("out", gate = gate), say("I added fades at both ends.")) })
        if (name == "landscape") assertEquals(VideosLayoutMode.LANDSCAPE, main { model.layoutMode })
        openFromHeader()
        send("Add fades")
        assertTrue("Senko's first step lands", poll(30.0) { transitions() == 1 && main { model.askHolding } })
        hideKeyboard()
        assertTrue("the sheet collapsed", poll(5.0) { detent() == app.getString(R.string.editor_chat_collapsed) })
        Thread.sleep(400)
        assertTransportAboveTheSheet("$name, Senko working")
        assertTrue("the playhead head above the sheet", dp("videos.timeline.playhead").bottom <= dp("videos.ask.panel").top + 1 || name == "landscape")
        assertFalse("Undo waits", enabled("videos.undo"))
        shot("p4-ask-transport-$name")
        // The head scrubs left, toward the start.
        if (name == "portrait") {
            val before = main { model.frame }
            node("videos.timeline.playhead").performTouchInput { swipe(center, center - Offset(30 * density, 0f), 300) }
            assertTrue("the head scrubbed: ${main { model.frame }}", waitFor(10.0) { model.frame < before })
        }
        // Clips wait: a tap on the title's tile selects nothing.
        if (exists("videos.timeline.clip.$title") == 1) node("videos.timeline.clip.$title").performClick()
        Thread.sleep(300)
        assertTrue("the clips wait", main { model.selected == null })
        // Play plays while Senko still works…
        node("videos.transport.play").performClick()
        assertTrue("Play plays", waitFor(5.0) { model.isPlaying })
        gate.complete(Unit)
        // …and Senko's second step stops it, before the sequence ends.
        assertTrue("Senko's second step lands", poll(30.0) { transitions() == 2 })
        assertTrue("the step stopped playback", waitFor(5.0) { !model.isPlaying })
        val duration = main { model.sequence.optLong("durationFrames") }
        assertTrue("stopped by the step, not the end: ${main { model.frame }} of $duration", main { model.frame } < duration - 1)
        assertTrue("the message ends", waitFor(30.0) { !answering && !model.askHolding && !model.busy })
        // The composer takes the keyboard back as the message ends; the test activity pans for it (VideosActivity doesn't).
        hideKeyboard()
        assertTransportAboveTheSheet("$name, updated")
        assertEquals("one Senko step", 1, past.count { it == VideosAsk.EDIT_LABEL })
        assertNull(main { model.error })
    }

    /** A long reply: the collapsed sheet stays under the transport, so Play stays above it and in reach, and its Expand
     *  shows the reply with Updated and Undo. iOS twin: testLongReplyKeepsTransportInReach. */
    @Test fun longReplyKeepsTransportInReach() = longReply("portrait")

    /** The same on a landscape phone. iOS twin: testLongReplyKeepsTransportInReachInLandscape. */
    @Test fun longReplyKeepsTransportInReachInLandscape() {
        assumeTrue("a landscape window (wm size 2400x1080)", landscape)
        longReply("landscape")
    }

    /**
     * The shortest landscape phones (360 dp tall, `wm size 2100x945` at 420 dpi: 308 dp after the system bars): the short
     * window's one-row composer keeps the collapsed sheet small enough that Play stays whole above it (R10). Skipped in
     * other windows.
     */
    @Test fun aShortLandscapePhoneKeepsPlayAboveTheCollapsedSheet() {
        val config = instrumentation.targetContext.resources.configuration
        assumeTrue("a 360 dp landscape phone (wm size 2100x945)", landscape && config.screenHeightDp <= 320)
        longReply("landscape-360")
        val composer = dp("videos.ask.composer")
        assertTrue("one row: $composer", composer.height <= 80f)
    }

    private fun longReply(name: String) {
        val lines = (1..14).joinToString("\n\n") { "Line $it: the fade at the start eases the colour matte in over twelve frames." }
        launch(turns = { listOf(fade(), say(lines)) })
        openFromHeader()
        askAndWait("Add a fade")
        hideKeyboard()
        Thread.sleep(500)
        assertEquals(app.getString(R.string.editor_chat_collapsed), detent())
        assertTransportAboveTheSheet("$name, long reply")
        shot("p4-ask-long-reply-$name")
        expand()
        assertTrue("Undo shows", poll(10.0) { exists("videos.ask.undo") == 1 })
        val undo = dp("videos.ask.undo"); val panel = dp("videos.ask.panel")
        assertTrue("Undo whole in the panel: $undo $panel", undo.top >= panel.top - 1 && undo.bottom <= panel.bottom + 1 && undo.height >= 47f)
    }

    /** A title being typed, then the context bar's Ask Senko and a message: the typed text is written first, as its own
     *  step, and Senko's comes after it. */
    @Test fun askSettlesTypingFirst() {
        launch()
        val target = main { model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }.firstNotNullOf { VideoTitleModel.firstTitle(it) } }
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(target.clip))) }
        assertTrue(waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == target.clip })
        main { model.titles.begin(target, "Senko", inline = true) }
        assertTrue("the title is typed on the preview", poll(10.0) { exists("videos.preview.titleField") == 1 })
        node("videos.preview.titleField").performTextInput("!")
        assertTrue(poll(5.0) { editable("videos.preview.titleField").contains("!") })
        val ask = clipAskSenko()
        assertTrue("the title's clip shows its Ask Senko", poll(10.0) { enabled(ask) })
        node(ask).performClick()
        assertTrue(poll(10.0) { exists("videos.ask.panel") == 1 })
        waitForChat()
        askAndWait("Add a fade")
        assertTrue("typing ended", poll(10.0) { exists("videos.preview.titleField") == 0 })
        node("videos.ask.minimize").performClick()
        assertTrue(poll(5.0) { exists("videos.ask.panel") == 0 })
        val labels = history().map { it.first }
        assertEquals("the typed text is its own step, then Senko's: $labels", listOf("Edit title text", "Senko edit"), labels.takeLast(2))
        val texts = main { model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }
            .mapNotNull { clip -> VideoTitleModel.firstTitle(clip)?.let { model.titles.param(it, "text")?.toString() } } }
        assertEquals("the title reads the typed text", listOf("Senko!"), texts)
    }

    // Placement

    /** Wide (the rule lowered) and back to compact: the same host, the same chat and the draft in its field. */
    @Test fun panelSurvivesLayoutSwitch() {
        main { VideosLayout.wideMinWidthOverride = 300f }
        launch()
        assertTrue("wide", poll(10.0) { main { model.layoutMode } == VideosLayoutMode.WIDE })
        openFromHeader()
        val host = main { model.askPanel.host }
        val session = main { model.askPanel.session }
        node("videos.ask.field").performTextInput("Add a fade")
        assertTrue(poll(5.0) { chat?.inputText?.value == "Add a fade" })
        main { VideosLayout.wideMinWidthOverride = 100_000f }
        assertTrue("compact", poll(10.0) { main { model.layoutMode } != VideosLayoutMode.WIDE && exists("videos.inspector") == 0 })
        assertTrue("the panel survives", poll(5.0) { exists("videos.ask.panel") == 1 })
        assertSame(host, main { model.askPanel.host })
        assertSame(session, main { model.askPanel.session })
        assertEquals("the field keeps its draft", "Add a fade", chat?.inputText?.value)
        main { VideosLayout.wideMinWidthOverride = 300f }
        assertTrue("wide again", poll(10.0) { exists("videos.inspector") == 1 && exists("videos.ask.panel") == 1 })
        assertTrue("Send is on", poll(5.0) { enabled("videos.ask.send") })
        node("videos.ask.send").performClick()
        assertTrue("the fade lands", poll(30.0) { transitions() == 1 })
    }

    /** Tabletop (the debug crease) uses the shared sheet (the plan's decision): it opens as the sheet, and once Senko's edit
     *  collapses it, Play sits on the flat half above it and plays. iOS twin: testAskPanelOnTabletop. */
    @Test fun tabletopUsesTheSharedSheet() {
        main { VideosLayout.debugTabletopAnyWindow = true }
        launch()
        assertTrue("tabletop", poll(10.0) { main { model.layoutMode } == VideosLayoutMode.TABLETOP })
        openFromHeader()
        assertEquals("the sheet", app.getString(R.string.editor_chat_half), detent())
        askAndWait("Add a fade")
        hideKeyboard()
        assertEquals(app.getString(R.string.editor_chat_collapsed), detent())
        assertTransportAboveTheSheet("tabletop")
        node("videos.transport.play").performClick()
        assertTrue("Play plays", waitFor(5.0) { model.isPlaying })
        main { model.togglePlay() }
        shot("p4-ask-tabletop")
    }

    /** On a tablet-sized window (the Fold open flat, `wm size reset`) the panel is a side column on the trailing edge: the
     *  editor moves over (its bar ends where the panel starts) and takes the room back on close. Skipped on a phone window. */
    @Test fun onATabletWindowThePanelIsASideColumn() {
        val config = instrumentation.targetContext.resources.configuration
        assumeTrue("a tablet-sized window (wm size reset)", config.screenWidthDp >= 700 && config.screenHeightDp >= 480 && hinge() == null)
        launch()
        val before = dp("videos.editor.bar")
        openFromHeader()
        val panel = dp("videos.ask.panel"); val bar = dp("videos.editor.bar")
        assertTrue("a column on the end edge: $panel of $before", panel.right >= before.right - 1 && panel.width <= 421f)
        assertTrue("the editor moved over: $bar $panel", bar.right <= panel.left + 1)
        assertEquals("no sheet grabber", 0, exists("videos.ask.grabber"))
        shot("p4-ask-side-column")
        node("videos.ask.minimize").performClick()
        assertTrue("the editor takes its room back", poll(5.0) { exists("videos.ask.panel") == 0 && dp("videos.editor.bar").right >= before.right - 1 })
    }

    /** The window's separating vertical hinge (window px), if any: the Fold in book posture (`adb emu posture 2`). */
    private fun hinge(): android.graphics.Rect? = runBlocking {
        val info = kotlinx.coroutines.withTimeoutOrNull(3_000) {
            androidx.window.layout.WindowInfoTracker.getOrCreate(compose.activity).windowLayoutInfo(compose.activity).first()
        }
        info?.displayFeatures?.filterIsInstance<androidx.window.layout.FoldingFeature>()?.firstOrNull {
            it.orientation == androidx.window.layout.FoldingFeature.Orientation.VERTICAL &&
                (it.isSeparating || it.occlusionType == androidx.window.layout.FoldingFeature.OcclusionType.FULL)
        }?.bounds
    }

    /** Beyond a vertical hinge (book posture) the panel takes the pane after it, and the editor keeps the reading-start
     *  pane: the bar ends at the hinge. Skipped without one. */
    @Test fun beyondAVerticalHingeThePanelTakesTheOtherPane() {
        val fold = hinge()
        assumeTrue("a vertical hinge (adb emu posture 2)", fold != null)
        launch()
        openFromHeader()
        val left = fold!!.left / density; val right = fold.right / density
        val panel = dp("videos.ask.panel"); val bar = dp("videos.editor.bar")
        assertTrue("the panel beyond the hinge: $panel, hinge $left–$right", panel.left >= right - 1)
        assertTrue("the editor in the reading-start pane: $bar, hinge $left", bar.right <= left + 1)
        assertEquals("no sheet grabber", 0, exists("videos.ask.grabber"))
        assertTrue("Play in the editor's pane", dp("videos.transport.play").right <= left + 1)
        shot("p4-ask-beyond-hinge")
    }

    // The chat list

    /** A chat-list row (VideosActivity's extras): openID opens the project with the panel at half and no chip, from the
     *  library and over another open project; a gone project clears the request, so a later manual open never pops it. */
    @Test fun aChatListRowOpensTheProjectWithThePanel() {
        launch(turns = { listOf(say("Hello.")) })
        val other = fixture("Other fixture")
        val id = UUID.fromString(other.name)
        // Over the open project: it closes as Done does, then the other opens with the panel.
        main { model.openID(id, ask = true) }
        assertTrue("the other project opens", waitFor(30.0) { model.open && model.projectID == id && !model.busy })
        assertTrue("with the panel", poll(20.0) { exists("videos.ask.panel") == 1 })
        waitForChat()
        assertEquals(id, main { model.askPanel.projectID })
        assertEquals(app.getString(R.string.editor_chat_half), detent())
        assertEquals("a chat-list open has no chip", 0, exists("videos.ask.chip"))
        assertNull(main { model.askWhenOpened })
        // A gone project clears the request.
        val gone = UUID.randomUUID()
        main { model.closeAsk(); model.close { model.openID(gone, ask = true) } }
        assertTrue(waitFor(30.0) { model.askWhenOpened == null && !model.busy && !model.open })
        main { model.error = null }
        // The same tap from the library: the project opens with the panel.
        main { model.openID(UUID.fromString(root.name), ask = true) }
        assertTrue(waitFor(30.0) { model.open && model.projectID == UUID.fromString(root.name) && !model.busy })
        assertTrue("with the panel", poll(20.0) { exists("videos.ask.panel") == 1 })
    }

    /** A chat-list tap while other work keeps the editor busy (an export): the close is dropped, so the tap neither loops on
     *  the main thread nor keeps its request; once the editor is free, a tap opens the other project (Photos' fix round). */
    @Test fun aChatListTapWhileBusyNeitherLoopsNorKeepsTheRequest() {
        launch(turns = { listOf(say("Hello.")) })
        val other = fixture("Other fixture")
        val id = UUID.fromString(other.name)
        main { model.export("mp4") }
        assertTrue("the export runs", waitFor(10.0) { model.busy })
        main { model.openID(id, ask = true) }
        assertTrue("the busy project stays open", main { model.open && model.projectID == UUID.fromString(root.name) })
        assertNull("the request is cleared", main { model.askWhenOpened })
        main { model.cancelExport() }
        assertTrue(waitFor(60.0) { !model.busy })
        main { model.error = null; model.sharingHandled() }
        main { model.openID(id, ask = true) }
        assertTrue("the other project opens", waitFor(30.0) { model.open && model.projectID == id && !model.busy })
    }

    // senko-videos from Senko's shell on the open project (R9, Review Focus 3)

    /**
     * During a panel message, the chat's own senko-videos `run` on the project (VideosOffloadHandler.dispatch, what the
     * shell's call runs on the main thread) goes through the panel's host and lands in the message's one Undo step; a run
     * from another chat, or from none, is refused busy with the host's words; once the message has ended nothing is routed,
     * and another writer's step turns Undo off.
     */
    @Test fun theChatsOwnSenkoVideosRunJoinsTheMessagesStep() {
        launch(turns = { listOf(fade(), wait) })
        openFromHeader()
        val before = past
        val project = checkNotNull(main { model.projectID })
        send("Add a fade")
        assertTrue("Senko holds the editor", poll(30.0) { main { model.askHolding } && transitions() == 1 })
        val session = checkNotNull(chat).currentSessionId
        val host = checkNotNull(main { model.askPanel.host })
        fun run(effect: String): List<String> = listOf("run", project.toString(), JSONObject().put("version", version())
            .put("id", "effects.apply").put("params", JSONObject().put("clips", JSONArray().put(matte)).put("effect", effect)).toString())
        assertEquals("the panel's chat routes to the panel's host", VideosOffloadHandler.Route.Host(host),
            runBlocking(Dispatchers.Main) { VideosOffloadHandler.route(run("tint"), session) })
        val routed = runBlocking(Dispatchers.Main) { VideosOffloadHandler.dispatch(run("tint"), session) }
        assertNotNull("the host ran it", routed)
        assertTrue("the routed run landed", poll(10.0) { main { model.sequence.toString() }.contains("tint") })
        for (other in listOf(UUID.randomUUID().toString(), null)) {
            val refused = runCatching { runBlocking(Dispatchers.Main) { VideosOffloadHandler.dispatch(run("gaussian_blur"), other) } }
            assertEquals("another chat's run is refused busy", VideosOffloadHandler.BUSY, refused.exceptionOrNull()?.message)
        }
        // The message ends (the panel's ✕ is Stop): Senko's fade and the chat's run are one step.
        main { model.closeAsk() }
        assertTrue(waitFor(30.0) { !model.askHolding && !model.busy && !answering })
        assertEquals("one Senko step", before + VideosAsk.EDIT_LABEL, past)
        assertEquals(EditorPanelUndo.Available, main { host.state.undo.value })
        // With no message running nothing is routed: the run goes to the engine as another writer, and Undo turns off.
        assertEquals(VideosOffloadHandler.Route.Engine, runBlocking(Dispatchers.Main) { VideosOffloadHandler.route(run("gaussian_blur"), session) })
        assertNull("the engine runs it", runBlocking(Dispatchers.Main) { VideosOffloadHandler.dispatch(run("gaussian_blur"), session) })
        val steps = past.size
        main { model.run("effects.apply", JSONObject().put("clips", JSONArray().put(matte)).put("effect", "gaussian_blur")) }
        assertTrue("another writer's step: ${main { model.error }}", waitFor(10.0) { !model.busy && past.size == steps + 1 })
        // The editor shows the step on its next frame, and the panel follows it (VideosScreen's projectChanged).
        assertTrue("turns Undo off", poll(10.0) { main { host.state.undo.value } is EditorPanelUndo.Unavailable })
    }

    /** The project file's version as senko-videos reads it (the engine's digest of `project.fcproj`). */
    private fun version(): String = MessageDigest.getInstance("SHA-256").digest(File(root, "project.fcproj").readBytes()).joinToString("") { "%02x".format(it) }

    // No model

    /**
     * No model set up (the panel's chat on the real provider path): the send's error comes with "Open AI Settings", a 48 dp
     * target, which opens Settings and closes the project. Skipped where a model is set up. iOS twin:
     * testWithNoModelThePanelOffersAISettings.
     */
    @Test fun withNoModelThePanelOffersAISettings() {
        val senko = app as SenkoApp
        val setUp = runBlocking(Dispatchers.IO) {
            val repository = senko.providerRepositoryOrNull ?: return@runBlocking false
            repository.agentLoopEntries(null).any { entry -> repository.instance(entry.providerInstanceId)?.let { repository.usableApiKey(it) } != null }
        }
        assumeTrue("this device has a model set up", !setUp)
        launch()
        main { model.askProviderOverride = null }
        openFromHeader()
        send("Add a fade")
        assertTrue(poll(10.0) { exists("videos.ask.settings") == 1 })
        assertTrue("the settings action is a 48 dp target", dp("videos.ask.settings").height >= 47.5f)
    }
}
