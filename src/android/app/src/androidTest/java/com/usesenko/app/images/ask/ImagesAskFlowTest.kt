package com.usesenko.app.images.ask

import android.app.Application
import android.content.ContextWrapper
import android.content.res.Configuration
import android.content.res.Resources
import android.util.Log
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertContentDescriptionContains
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.images.ImagesEditorLayout
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.images.ui.ImagesChrome
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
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
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.Locale
import java.util.UUID

/**
 * Ask Senko in the Photos editor on the real engine and the shared chat panel (phase 4 Task 7; spec §4, §7): the header's
 * Senko mark opens `images.ask.panel` at half, the canvas menu and the Move bar open it with the selection on its chip; a
 * scripted message edits the image while the sheet collapses, the panel's Undo takes it back, and the reopened panel shows
 * the earlier messages; a selection fill from the canvas menu; Back, Done and the app going to the background mid-message
 * stop Ask, squash and let go; the chat's own senko-images write lands in the message's one step, another chat's doesn't;
 * the panel keeps its chat across a compact ↔ wide switch; beyond a vertical hinge it takes the other pane while the canvas
 * keeps the reading-start one; a chat-list row opens the image with the panel; typing in its field never fires the tool
 * keys; the header keeps all five items at phone widths in English, French and German. The chat runs on scripted turns
 * (ImagesModel.askProviderOverride → ScriptedEditorChatProvider), as the DEBUG `imagesAskFake` extra does. iOS twin:
 * ImagesUITests' Ask tests and ImagesAskPanelTests.
 */
class ImagesAskFlowTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-ask-flow-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)
    private val projects = mutableSetOf<UUID>()
    private var savedActive: String? = null

    @Before fun setUp() {
        savedActive = ChatViewModelStore.activeSessionId
        val senko = app as SenkoApp
        rule.waitUntil(30_000) { senko.chatRepositoryOrNull != null && senko.providerRepositoryOrNull != null }
    }

    @After fun tearDown() {
        ImagesEditorLayout.debugTabletopAnyWindow = false
        ImagesEditorLayout.wideMinWidthOverride = null
        instrumentation.runOnMainSync { model.dropAsk() }
        val deadline = System.currentTimeMillis() + 30_000
        while ((model.state.value.busy || model.askHolding) && System.currentTimeMillis() < deadline) Thread.sleep(50)
        model.askProviderOverride = null; model.askPicturesOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
        // The images' chats go too (the first send made a row for each).
        val chats = (app as SenkoApp).chatRepositoryOrNull
        if (chats != null) runBlocking {
            for (id in projects) while (true) {
                val row = chats.newestSessionForDocument("photos", id.toString()) ?: break
                chats.deleteSession(row.id)
                instrumentation.runOnMainSync { ChatViewModelStore.release(row.id) }
            }
        }
        ChatViewModelStore.setActiveSession(savedActive)
    }

    // Helpers

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun exists(tag: String) = rule.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun node(tag: String): SemanticsNodeInteraction = rule.onNodeWithTag(tag, useUnmergedTree = true)
    private fun bounds(tag: String): Rect = node(tag).fetchSemanticsNode().boundsInWindow
    private fun document() = checkNotNull(model.state.value.document)
    private fun history(): List<String> = document().getJSONArray("history").let { a -> List(a.length()) { a.getString(it) } }
    private fun layers(): List<JSONObject> {
        val out = mutableListOf<JSONObject>()
        fun walk(a: JSONArray?) { if (a != null) for (i in 0 until a.length()) a.getJSONObject(i).let { out += it; walk(it.optJSONArray("children")) } }
        walk(document().optJSONArray("layers"))
        return out
    }
    private val chat: ChatViewModel? get() = model.askPanel.session?.vm?.value
    private val answering: Boolean get() = chat?.isStreaming?.value == true
    private fun detent(): String? = node("images.ask.grabber").fetchSemanticsNode().config.getOrElseNullable(SemanticsProperties.StateDescription) { null }

    private fun open(title: String = "Ask", width: Int = 240, height: Int = 160) {
        model.submit {}.get(); model.create(title, width, height, "white"); model.submit {}.get()
        model.run("layer.new.layer"); model.submit {}.get()
        model.run("edit.fill", JSONObject().put("color", "#2f6f8f")); model.submit {}.get()
        assertNull(model.state.value.error)
        projects += checkNotNull(model.state.value.project).id
    }
    private fun compact() { ImagesEditorLayout.wideMinWidthOverride = 100_000f; flush() }
    private fun wide() { ImagesEditorLayout.wideMinWidthOverride = 300f; flush() }
    private fun show(hinges: List<ImagesLayout.Rect> = emptyList()) {
        rule.setContent { SenkoTheme { ImagesScreen(model, hinges) {} } }
        flush()
    }
    /** The editor laid out at density 1.5, so the wide layout has a real canvas beside its rail and panel (iOS: -imagesDebugEditorWidth). */
    private fun showTablet() {
        rule.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides androidx.compose.ui.unit.Density(1.5f, density.fontScale)) {
                SenkoTheme { ImagesScreen(model, emptyList()) {} }
            }
        }
        flush()
    }

    private fun tool(json: JSONObject, name: String = ImagesAsk.TOOL_NAME) = ScriptedEditorTurns.Turn(tool = json, name = name)
    private val newLayer get() = tool(JSONObject().put("action", "edit").put("commands", """[{"id":"layer.new.layer","params":{}}]"""))
    private fun picture(prompt: String, mode: String) = tool(JSONObject().put("prompt", prompt).put("mode", mode), ImagesAsk.PICTURE_TOOL_NAME)
    private fun say(text: String) = ScriptedEditorTurns.Turn(text)
    private val wait = ScriptedEditorTurns.Turn(waitForever = true)
    /** The panel's chat answers from these turns (set before the panel first opens: its chat takes the model once). */
    private fun script(vararg turns: ScriptedEditorTurns.Turn) {
        model.askProviderOverride = ScriptedEditorChatProvider(ScriptedEditorTurns(turns.toList(), delayMs = 30, defaultName = ImagesAsk.TOOL_NAME), "Photos")
        model.askPicturesOverride = ScriptedImagesPictureGenerator()
    }

    /** The panel's chat is ready: open, attached and running on the script. */
    private fun waitForChat() = rule.waitUntil(20_000) { exists("images.ask.field") && chat != null && model.askPanel.session?.isOpen?.value == true }
    private fun openFromHeader() {
        rule.onNodeWithTag("images.ask").performClick()
        rule.waitUntil(10_000) { exists("images.ask.panel") }
        waitForChat()
        flush()
    }
    private fun send(text: String) {
        rule.waitUntil(20_000) { !model.state.value.busy }
        node("images.ask.field").performTextInput(text)
        rule.waitUntil(5_000) { chat?.inputText?.value == text }
        node("images.ask.send").performClick()
    }
    private fun askAndWait(text: String) {
        val replies = chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0
        send(text)
        rule.waitUntil(30_000) {
            !answering && !model.state.value.busy && !model.askHolding && (chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0) > replies
        }
        flush()
    }
    /** Sends a message that adds a layer and then waits until it is stopped: Ask holds the image with one change landed. */
    private fun askAndHold(): Int {
        val count = layers().size
        script(newLayer, wait)
        openFromHeader()
        send("Add a layer")
        rule.waitUntil(30_000) { layers().size == count + 1 && model.askHolding && answering }
        return count
    }
    private fun expand() {
        if (exists("images.ask.expand")) node("images.ask.expand").performClick()
        flush()
    }

    // Edit and Undo

    /**
     * The header opens the panel at half, empty, the active layer on its context line; a send adds a layer while the sheet
     * collapses; one "Senko Edit" step; the panel's Undo takes it back; a user edit after the next one turns Undo off;
     * ✕ closes it, and reopened it shows the earlier messages. The chat screen's active chat is untouched.
     */
    @Test fun askSenkoEditsAndUndoes() {
        open()
        compact()
        show()
        val count = layers().size
        val steps = history().size
        // The panel's Undo moved the image past what Senko last read: the second message reads it again before it edits.
        script(newLayer, say("Added a layer."), tool(JSONObject().put("action", "outline")), newLayer, say("Added another."))
        rule.onNodeWithTag("images.ask").assertIsDisplayed()
        openFromHeader()
        assertEquals("the panel opens at half", app.getString(R.string.editor_chat_half), detent())
        // The photo fits into what the sheet leaves of the canvas, so an edit's result is in view.
        rule.waitUntil("the photo fits above the sheet", 5_000) {
            val room = bounds("images.ask.panel").top - bounds("images.canvas").top
            document().getInt("height") * model.canvasFitScale * app.resources.displayMetrics.density <= room
        }
        assertFalse("no selection: no chip", exists("images.ask.chip"))
        assertEquals("the context line is the active layer", layers().first { it.getLong("id") == document().getLong("activeLayer") }.optString("name"),
            model.askPanel.host?.state?.contextLine?.value)
        // The sheet hangs in the editor below its bar: Done stays reachable.
        assertTrue("the sheet ends at the editor's bottom", bounds("images.ask.panel").bottom >= bounds("images.editor.area").bottom - 24)
        assertTrue("the editor's bar stays above the sheet", bounds("images.editor.done").bottom <= bounds("images.ask.panel").top + 1)
        askAndWait("Add a layer")
        assertEquals(count + 1, layers().size)
        assertEquals("one undo step", steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertEquals("the panel collapsed while Senko edited", app.getString(R.string.editor_chat_collapsed), detent())
        expand()
        rule.waitUntil(10_000) { exists("images.ask.undo") }
        node("images.ask.updated").assertIsDisplayed()
        node("images.ask.undo").assertIsEnabled().performClick()
        rule.waitUntil(20_000) { layers().size == count && !model.state.value.busy }
        assertEquals(steps, history().size)
        // Again, then the user's own edit: Undo stays, off, and says why.
        askAndWait("Add another")
        assertEquals(count + 1, layers().size)
        model.run("layer.new.layer"); flush()
        expand()
        rule.waitUntil(10_000) { exists("images.ask.undoOff") }
        node("images.ask.undoOff").assertIsNotEnabled()
        assertEquals("the chat screen's active chat is untouched", savedActive, ChatViewModelStore.activeSessionId)
        // ✕ closes the panel; reopened, it has the earlier messages.
        node("images.ask.minimize").performClick()
        rule.waitUntil(5_000) { !exists("images.ask.panel") }
        assertFalse(model.askOpen)
        openFromHeader()
        assertTrue("the reopened panel has the earlier messages", chat!!.uiMessages.value.any { it.role == "user" && it.content.contains("Add a layer") })
    }

    /**
     * Fix round 1 I2: typing in the panel on a portrait phone keeps the tall sheet. Only the panel avoids the keyboard, so
     * its container doesn't shrink into the short-window rule (one-row header) while the keyboard is up.
     */
    @Test fun typingInThePanelKeepsTheTallHeader() {
        // As ImagesActivity runs: edge to edge, the window resized for the keyboard (insets reach the editor, no pan).
        rule.runOnUiThread {
            rule.activity.enableEdgeToEdge()
            rule.activity.window.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        }
        open()
        compact()
        show()
        script(say("Hello."))
        openFromHeader()
        fun headerTall() = bounds("images.ask.context").top > bounds("images.ask.header").top + 8f * app.resources.displayMetrics.density
        assertTrue("a portrait phone: the two-line header", headerTall())
        val canvas = bounds("images.canvas")
        node("images.ask.field").performClick()
        rule.waitUntil(10_000) { imeVisible() }
        rule.waitForIdle()
        Thread.sleep(500)
        assertTrue("still the two-line header with the keyboard up", headerTall())
        // (The test's host window may still pan for the field; the editor's own height must not change.)
        assertEquals("the editor under the panel doesn't resize for the keyboard", canvas.height, bounds("images.canvas").height, 1f)
        val decor = rule.activity.window.decorView
        val imeTop = decor.height - (androidx.core.view.ViewCompat.getRootWindowInsets(decor)
            ?.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime())?.bottom ?: 0)
        assertTrue("the field stays above the keyboard", bounds("images.ask.field").bottom <= imeTop + 1f)
    }

    private fun imeVisible(): Boolean = androidx.core.view.ViewCompat.getRootWindowInsets(rule.activity.window.decorView)
        ?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true

    // The canvas menu's fill

    @Test fun askFillFromContextMenu() {
        open()
        compact()
        show()
        script(picture("A sun", "selection"), say("Filled it."))
        model.run("select.rect", JSONObject().put("x", 40).put("y", 30).put("width", 80).put("height", 60)); flush()
        rule.onNodeWithTag("images.tool.move").performScrollTo().performClick(); flush()
        assertEquals(ImagesTools.Inspector.MOVE, model.state.value.inspector)
        rule.onNodeWithTag("images.canvas").performTouchInput { longClick(center) }
        rule.waitUntil(10_000) { exists("images.menu.askSenko") }
        flush()
        rule.onNodeWithTag("images.menu.askSenko").assertIsEnabled().performClick()
        // The panel opens once the menu has gone, with the selection on its chip.
        rule.waitUntil(10_000) { exists("images.ask.panel") }
        waitForChat()
        assertFalse(exists("images.menu"))
        assertEquals("Selection · 80 × 60 px", model.askPanel.host?.state?.chip?.value?.label)
        node("images.ask.chip").assertIsDisplayed()
        askAndWait("Fill it with a sun")
        val fill = layers().firstOrNull { it.optString("name") == app.getString(R.string.images_ask_fill_layer) }
        assertNotNull("a Senko fill layer: ${layers().map { it.optString("name") }}", fill)
        assertEquals("the image keeps its selection", true, document().optBoolean("hasSelection"))
        assertEquals("Senko Edit", history().last())
        expand()
        rule.waitUntil(10_000) { exists("images.ask.undo") }
        node("images.ask.updated").assertIsDisplayed()
    }

    // Back, Done and the background mid-message

    /** Back with the panel open closes it, which is Stop: what landed is one step; the next Back leaves the image. */
    @Test fun backMidRunStopsAskThenClosesTheImage() {
        open()
        compact()
        show()
        val project = checkNotNull(model.state.value.project)
        val steps = history().size
        val count = askAndHold()
        rule.runOnUiThread { rule.activity.onBackPressedDispatcher.onBackPressed() }
        rule.waitUntil(20_000) { !exists("images.ask.panel") && !model.askHolding && !model.state.value.busy }
        assertFalse(answering)
        assertEquals("the editor stays", project.id, model.state.value.project?.id)
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        rule.runOnUiThread { rule.activity.onBackPressedDispatcher.onBackPressed() }
        rule.waitUntil(30_000) { model.state.value.project == null && !model.state.value.busy }
        assertNull(model.askPanel.host)
        // Senko's layer reached the file (History starts again at Open on Android), and no temporary channel stayed.
        model.open(project); flush()
        assertEquals(count + 1, layers().size)
        assertEquals(0, document().optJSONObject("channels")?.optJSONArray("alpha")?.length() ?: 0)
    }

    /** R7: Done mid-message stops the panel's chat, squashes, saves and closes; the host and chat go with the image. */
    @Test fun doneMidRunStopsAskAndCloses() {
        open()
        compact()
        show()
        val project = checkNotNull(model.state.value.project)
        val count = askAndHold()
        // Done stays usable while Ask holds the image; the other header items wait.
        rule.onNodeWithTag("images.editor.undo").assertIsNotEnabled()
        rule.onNodeWithTag("images.editor.done").assertIsEnabled().performClick()
        rule.waitUntil(30_000) { model.state.value.project == null && !model.state.value.busy }
        assertFalse("the message stopped", answering)
        assertFalse(model.askHolding)
        assertNull(model.askPanel.host)
        assertNull(model.askPanel.session)
        model.open(project); flush()
        assertEquals(count + 1, layers().size)
    }

    /**
     * R7: the app going to the background stops the panel's chat; what landed is squashed into one step and saved before
     * Ask lets go. The host stays, so the reopened panel shows Undo. The process lifecycle is driven directly.
     */
    @Test fun backgroundingStopsAskSquashesAndSaves() {
        open()
        compact()
        show()
        val steps = history().size
        askAndHold()
        val process = ProcessLifecycleOwner.get().lifecycle as LifecycleRegistry
        instrumentation.runOnMainSync { process.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE); process.handleLifecycleEvent(Lifecycle.Event.ON_STOP) }
        try {
            rule.waitUntil(20_000) { !model.askHolding && !model.state.value.busy && !answering }
            assertFalse("the panel closed with its chat", model.askOpen)
            assertEquals(steps + 1, history().size)
            assertEquals("Senko Edit", history().last())
            assertEquals("the image saved after the squash", model.state.value.identity, model.state.value.saved?.identity)
        } finally {
            instrumentation.runOnMainSync { process.handleLifecycleEvent(Lifecycle.Event.ON_START); process.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
        }
        val host = model.askPanel.host
        assertNotNull("the host stays for the reopened panel", host)
        rule.runOnUiThread { model.openAsk(withSelection = false) }
        rule.waitUntil(10_000) { exists("images.ask.panel") }
        assertSame(host, model.askPanel.host)
        assertEquals(EditorPanelUndo.Available, host!!.state.undo.value)
    }

    // The chat's own senko-images on the open image (T6 owed check)

    /**
     * Review Focus 3: during a panel message, a senko-images write from the panel's own chat (the shell's session id is the
     * chat's, ChatViewModel.currentSessionId) goes through the host (ImagesOffloadHandler's routing: messageHost) and lands
     * in the message's one Undo step; a write keyed on another chat, or on none, isn't routed: it stays its own step and
     * turns the panel's Undo off.
     */
    @Test fun theChatsOwnSenkoImagesWriteJoinsTheMessagesStep() {
        open()
        compact()
        show()
        val project = checkNotNull(model.state.value.project).id
        val steps = history().size
        val count = askAndHold()
        val session = checkNotNull(chat).currentSessionId
        val host = checkNotNull(model.askPanel.host)
        val routed = runBlocking(Dispatchers.Main) { ImagesEditorHost.messageHost(project, session) }
        assertSame("the panel's chat routes to the panel's host", host, routed)
        assertNull("another chat's write isn't the message's", runBlocking(Dispatchers.Main) { ImagesEditorHost.messageHost(project, UUID.randomUUID().toString()) })
        assertNull("a write with no chat isn't either", runBlocking(Dispatchers.Main) { ImagesEditorHost.messageHost(project, null) })
        val version = model.submit { model.versionForAgent(project) }.get()
        runBlocking(Dispatchers.Main) {
            host.agentEdit(checkNotNull(model.state.value.identity).revision, """[{"id":"layer.new.layer","params":{}}]""", version)
        }
        assertEquals("the routed write landed", count + 2, layers().size)
        // The message ends (the panel's ✕ is Stop): Senko's edit and the chat's write are one step.
        rule.runOnUiThread { model.closeAsk() }
        rule.waitUntil(20_000) { !model.askHolding && !model.state.value.busy && !answering }
        flush()
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        // With no message running nothing is routed: another chat's write goes to the editor as its own step.
        assertNull(runBlocking(Dispatchers.Main) { ImagesEditorHost.messageHost(project, session) })
        model.submit { model.editForAgent(project, checkNotNull(model.state.value.identity).revision, """[{"id":"layer.new.layer","params":{}}]""") }.get()
        flush()
        assertEquals(steps + 2, history().size)
        rule.waitUntil(5_000) { host.state.undo.value is EditorPanelUndo.Unavailable }
    }

    // Layouts

    /** The panel keeps its host, chat and draft across a compact ↔ wide switch. */
    @Test fun thePanelSurvivesCompactWideSwitch() {
        open()
        compact()
        showTablet()
        script(newLayer, say("Added."))
        openFromHeader()
        val host = model.askPanel.host
        val session = model.askPanel.session
        node("images.ask.field").performTextInput("Keep me")
        rule.waitUntil(5_000) { chat?.inputText?.value == "Keep me" }
        wide()
        rule.onNodeWithTag("images.tools").assertExists()
        assertTrue(model.askOpen)
        assertSame(host, model.askPanel.host); assertSame(session, model.askPanel.session)
        rule.onNodeWithTag("images.ask").assertTextContains(app.getString(R.string.deck_ask))
        assertEquals("Keep me", chat?.inputText?.value)
        compact()
        assertSame(host, model.askPanel.host)
        assertEquals("Keep me", chat?.inputText?.value)
        // And it still runs on wide.
        wide()
        node("images.ask.send").performClick()
        rule.waitUntil(30_000) { !answering && !model.state.value.busy && history().last() == "Senko Edit" }
    }

    /**
     * Beyond a vertical hinge (an open fold): the panel takes the pane the editor leaves, and the canvas keeps the
     * reading-start pane whether the panel is open or not; closing it gives the pane back. The hinge is given to the screen
     * as the Activity's window layout would.
     */
    @Test fun beyondAVerticalHingeThePanelTakesTheOtherPane() {
        open()
        compact()
        val metrics = app.resources.displayMetrics
        val middle = metrics.widthPixels / 2
        show(hinges = listOf(ImagesLayout.Rect(middle - 10, 0, middle + 10, metrics.heightPixels)))
        script(say("Hello."))
        val area = bounds("images.editor.area")
        val canvas = bounds("images.canvas")
        assertTrue("the editor keeps the reading-start pane: $area", area.right <= middle - 10 + 1f)
        openFromHeader()
        val panel = bounds("images.ask.panel")
        Log.i("ImagesAskFlow", "hinge at $middle: editor $area, canvas $canvas, panel $panel")
        assertFalse("beyond the hinge: no grabber", exists("images.ask.grabber"))
        assertTrue("the panel is beyond the hinge: $panel", panel.left >= middle + 10 - 1f && panel.width > 0f)
        assertEquals("the canvas never moves", canvas, bounds("images.canvas"))
        node("images.ask.minimize").performClick()
        rule.waitUntil(5_000) { !exists("images.ask.panel") }
        assertEquals(canvas, bounds("images.canvas"))
    }

    /** A tablet-sized window (700 × 480 dp and up): the panel is a side column on the trailing edge, the editor moved over. */
    @Test fun onATabletWindowThePanelIsASideColumn() {
        val configuration = app.resources.configuration
        org.junit.Assume.assumeTrue("a tablet-sized window", configuration.screenWidthDp >= 700 && configuration.screenHeightDp >= 480)
        open()
        show()
        script(say("Hello."))
        openFromHeader()
        assertFalse("a side column has no grabber", exists("images.ask.grabber"))
        val panel = bounds("images.ask.panel")
        val area = bounds("images.editor.area")
        assertTrue("the editor moved over, never under it: $area $panel", area.right <= panel.left + 1f)
        rule.onNodeWithTag("images.editor.done").assertIsDisplayed()
        node("images.ask.minimize").performClick()
        rule.waitUntil(5_000) { !exists("images.ask.panel") }
        assertTrue("the editor takes the room back", bounds("images.editor.area").right > panel.left + 1f)
    }

    /** Tabletop uses the shared placement (the plan's decision): the phone's sheet over the editor. */
    @Test fun tabletopUsesTheSharedSheet() {
        open()
        ImagesEditorLayout.debugTabletopAnyWindow = true
        show()
        rule.onNodeWithTag("images.tabletop.flat").assertExists()
        script(say("Hello."))
        openFromHeader()
        assertTrue("the sheet", exists("images.ask.grabber"))
        assertTrue("…in the editor", bounds("images.ask.panel").bottom <= bounds("images.editor.area").bottom + 1)
    }

    // A chat-list row

    /** A chat-list row (EditorDocumentCatalog → ImagesActivity's ask extra → openID) opens the image with the panel at half. */
    @Test fun aChatListRowOpensTheImageWithThePanel() {
        open()
        val project = checkNotNull(model.state.value.project).id
        model.library(); model.submit {}.get()
        compact()
        show()
        script(say("Hello."))
        rule.runOnUiThread { model.openID(project, ask = true) }
        rule.waitUntil(20_000) { exists("images.ask.panel") }
        waitForChat()
        assertEquals(project, model.askPanel.projectID)
        assertEquals(app.getString(R.string.editor_chat_half), detent())
        assertFalse("a chat-list open has no chip", exists("images.ask.chip"))
        assertNull(model.askWhenOpened)
        // A gone image clears the request, so a later manual open never pops the panel.
        val gone = UUID.randomUUID()
        rule.runOnUiThread { model.closeAsk(); model.close { model.openID(gone, ask = true) } }
        rule.waitUntil(30_000) { model.askWhenOpened == null && !model.state.value.busy && model.state.value.project == null }
        rule.runOnUiThread { model.error(null) }
    }

    // The Move bar and the keys

    @Test fun moveBarOpensAskAndTheFieldKeepsTheKeys() {
        open()
        compact()
        show()
        script(say("Hello."))
        model.run("select.rect", JSONObject().put("x", 10).put("y", 10).put("width", 20).put("height", 30)); flush()
        rule.onNodeWithTag("images.tool.move").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.move.ask").assertIsDisplayed().performClick()
        rule.waitUntil(10_000) { exists("images.ask.panel") }
        waitForChat()
        assertEquals("Selection · 20 × 30 px", model.askPanel.host?.state?.chip?.value?.label)
        // The field has the keys: V and B type into it, never switch tools.
        node("images.ask.field").performClick()
        rule.waitForIdle()
        for (code in listOf(KeyEvent.KEYCODE_V, KeyEvent.KEYCODE_B)) {
            instrumentation.sendKeyDownUpSync(code); flush()
        }
        assertEquals(ImagesTools.Inspector.MOVE, model.state.value.inspector)
        assertEquals("vb", chat?.inputText?.value)
        // The chip's ✕ takes the selection off the next message.
        node("images.ask.chip.remove").performClick()
        rule.waitUntil(5_000) { !exists("images.ask.chip") }
    }

    // The header (ImagesChrome's rule), measured

    @Test fun headerFitsInEnglishFrenchAndGerman() {
        open()
        compact()
        var width by mutableIntStateOf(411)
        var language by mutableStateOf("en")
        rule.setContent {
            val base = LocalContext.current
            val baseConfiguration = LocalConfiguration.current
            val configuration = remember(baseConfiguration, language) { Configuration(baseConfiguration).apply { setLocale(Locale.forLanguageTag(language)) } }
            val localized = remember(base, configuration) { base.createConfigurationContext(configuration) }
            val context = remember(base, localized) { object : ContextWrapper(base) { override fun getResources(): Resources = localized.resources } }
            CompositionLocalProvider(LocalContext provides context, LocalConfiguration provides configuration, LocalResources provides localized.resources) {
                SenkoTheme {
                    Box(Modifier.requiredWidth(width.dp).fillMaxHeight()) { ImagesScreen(model, emptyList()) {} }
                }
            }
        }
        flush()
        val report = StringBuilder()
        for (lang in listOf("en", "fr", "de")) for (w in listOf(411, 360)) {
            language = lang; width = w; flush()
            fun dp(tag: String): Rect = rule.onNodeWithTag(tag).getBoundsInRoot().let { Rect(it.left.value, it.top.value, it.right.value, it.bottom.value) }
            val area = dp("images.editor.area")
            assertEquals("the editor is $w dp wide", w.toFloat(), area.width, 1f)
            val items = ImagesChrome.headerItems(w)
            val tags = items.map {
                when (it) {
                    com.usesenko.app.images.ui.ImagesHeaderItem.UNDO -> "images.editor.undo"
                    com.usesenko.app.images.ui.ImagesHeaderItem.REDO -> "images.editor.redo"
                    com.usesenko.app.images.ui.ImagesHeaderItem.ASK -> "images.ask"
                    com.usesenko.app.images.ui.ImagesHeaderItem.SHARE -> "images.editor.share"
                    com.usesenko.app.images.ui.ImagesHeaderItem.MORE -> "images.editor.more"
                }
            }
            assertEquals("all five items from 320 dp", 5, tags.size)
            val frames = tags.map { dp(it) }
            frames.forEachIndexed { i, f ->
                assertEquals("${tags[i]} is a 48 dp target ($lang $w)", 48f, f.width, 0.6f)
                assertTrue("${tags[i]} is 48 dp tall", f.height >= 47.4f)
                if (i > 0) assertEquals("${tags[i]} sits right after ${tags[i - 1]} ($lang $w)", frames[i - 1].right, f.left, 0.6f)
            }
            assertTrue("the trailing buttons end inside the margin ($lang $w)", frames.last().right <= area.right - ImagesChrome.HEADER_MARGIN_DP + 0.6f)
            val done = dp("images.editor.done")
            assertEquals("the close X is a 48 dp target ($lang $w)", 48f, done.width, 0.6f)
            val spare = frames.first().left - done.right
            assertTrue("the X ends before Undo, with the gap ($lang $w: $spare)", spare >= ImagesChrome.HEADER_GAP_DP - 0.6f)
            rule.onNodeWithTag("images.editor.done").assertContentDescriptionContains(stringOf(lang, R.string.common_close))
            report.append("$lang@$w: done=${done.left}…${done.right} buttons=${frames.first().left}…${frames.last().right} spare=${"%.1f".format(spare)}\n")
        }
        Log.i("FITREPORT", report.toString())
    }

    private fun stringOf(language: String, id: Int): String =
        app.createConfigurationContext(Configuration(app.resources.configuration).apply { setLocale(Locale.forLanguageTag(language)) }).getString(id)
}
