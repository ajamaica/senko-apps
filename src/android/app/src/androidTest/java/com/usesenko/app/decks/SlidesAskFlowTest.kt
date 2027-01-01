package com.usesenko.app.decks

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.decks.ask.ScriptedSlidesImageGenerator
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.decks.office.SlideContextMenu
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Ask Senko in the Slides editor on the real engine and the shared chat panel (phase 3 Task 8; spec §4, §7): the top bar,
 * the Home ribbon and the canvas menu open `slides.ask.panel` at half (the menu with the chip); a scripted message edits a
 * slide while the panel collapses, Undo reverts it, and the reopened panel shows the earlier messages; a picture and an
 * edit are one "Senko edit"; Done, Back and the app going to the background mid-message squash first; the largest font
 * scale keeps the field and Send above the keyboard; on a fold the panel takes the second pane. The chat runs on the same
 * scripted turns as the old card did (DeckModel.askRunnerOverride → ScriptedEditorChatProvider). iOS twin:
 * OfficeSlidesUITests' Ask tests and SlidesAskPanelTests.
 */
@RunWith(AndroidJUnit4::class)
class SlidesAskFlowTest {
    @get:Rule val rule = createAndroidComposeRule<DeckActivity>()

    // The application's model, not rule.activity's: some tests finish the activity (Done).
    private val app get() = androidx.test.core.app.ApplicationProvider.getApplicationContext<android.app.Application>()
    private val model get() = DeckModel.get(app)
    private val created = mutableListOf<DeckModel.Project>()
    private var savedActive: String? = null

    /** Polls [condition] without the compose rule, which needs a live activity. */
    private fun until(ms: Long, what: String = "condition", condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + ms
        while (!condition()) {
            if (System.currentTimeMillis() > deadline) throw AssertionError("timed out waiting for $what")
            Thread.sleep(30)
        }
    }
    private fun onMain(block: () -> Unit) = InstrumentationRegistry.getInstrumentation().runOnMainSync(block)

    private fun settle() = until(20_000, "an idle model") { !model.busy }
    private fun exists(tag: String) = rule.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun node(tag: String): SemanticsNodeInteraction = rule.onNodeWithTag(tag, useUnmergedTree = true)
    private fun shapes() = model.state.optJSONObject("slide")?.optJSONArray("shapes")?.let { a -> List(a.length()) { a.getJSONObject(it) } } ?: emptyList()
    private fun undoLabel(): String = model.office { (query("document.inspect") as JSONObject).optString("undo") }
    private val chat: ChatViewModel? get() = model.askPanel.session?.vm?.value
    private val answering: Boolean get() = chat?.isStreaming?.value == true

    private fun closeOpenDeck() {
        settle()
        if (model.opened) { onMain { model.back() }; until(20_000, "the deck to close") { !model.busy && !model.opened } }
    }

    @Before fun fresh() {
        savedActive = ChatViewModelStore.activeSessionId
        closeOpenDeck()
        model.askRunnerOverride = null
        model.askImagesOverride = null
    }

    @After fun cleanUp() {
        com.usesenko.app.office.editor.resetWindow()
        com.usesenko.app.office.editor.shell("settings put system font_scale 1.0")
        closeOpenDeck()
        model.askRunnerOverride = null
        model.askImagesOverride = null
        val chats = (app as com.usesenko.app.SenkoApp).chatRepositoryOrNull
        created.forEach { project ->
            runCatching { model.office { officeDelete(project) } }
            // The decks' chats go too (the first send made a row for each).
            if (chats != null) runBlocking {
                while (true) {
                    val row = chats.newestSessionForDocument("slides", project.id) ?: break
                    chats.deleteSession(row.id)
                    onMain { ChatViewModelStore.release(row.id) }
                }
            }
        }
        created.clear()
    }

    private fun openNew(): DeckModel.Project {
        settle()
        val project = model.office { officeCreate() }
        created += project
        rule.runOnUiThread { model.openID(project.id) }
        rule.waitUntil(20_000) { exists("office.title") || exists("office.close") }
        settle()
        return project
    }

    private fun window(size: String, density: Int) {
        com.usesenko.app.office.editor.shell("wm size $size")
        com.usesenko.app.office.editor.shell("wm density $density")
        rule.waitForIdle()
        Thread.sleep(1_500)
    }

    private fun script(vararg turns: ScriptedEditorTurns.Turn) {
        model.askRunnerOverride = ScriptedEditorTurns(turns.toList(), delayMs = 30, defaultName = SlidesAsk.TOOL_NAME)
    }

    private fun edit(text: String) = ScriptedEditorTurns.Turn(tool = JSONObject().put("action", "edit")
        .put("commands", """[{"id":"insert.textBox","params":{"text":"$text","rect":[80,80,320,60]}}]"""))

    /** The panel's chat is ready: open, attached and running on the script. */
    private fun waitForChat() = rule.waitUntil(20_000) { exists("slides.ask.field") && chat != null && model.askPanel.session?.isOpen?.value == true }

    private fun openPanelFromTheTopBar() {
        rule.onNodeWithTag("office.ask").performClick()
        rule.waitUntil(10_000) { exists("slides.ask.panel") }
        waitForChat()
    }

    private fun detent(): String? = node("slides.ask.grabber").fetchSemanticsNode().config
        .getOrElseNullable(SemanticsProperties.StateDescription) { null }

    private fun send(text: String) {
        node("slides.ask.field").performTextInput(text)
        rule.waitUntil(5_000) { chat?.inputText?.value == text }
        node("slides.ask.send").performClick()
    }

    private fun askAndWait(text: String) {
        val replies = chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0
        send(text)
        rule.waitUntil(30_000) {
            !answering && !model.busy && !model.askHolding && (chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0) > replies
        }
    }

    /** Sends two edits, then a turn that waits until the message stops: Ask holds the deck with two boxes landed. */
    private fun askAndHold() {
        script(edit("One"), edit("Two"), ScriptedEditorTurns.Turn(waitForever = true))
        openPanelFromTheTopBar()
        send("Add two boxes")
        rule.waitUntil(30_000) { shapes().count { it.optString("text") in listOf("One", "Two") } == 2 && model.askHolding && answering }
    }

    private fun selectedCentre(): androidx.compose.ui.geometry.Offset {
        val id = SlideContextMenu.selected(model.state).first()
        val box = shapes().first { it.optLong("id") == id }.getJSONArray("box")
        val node = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode()
        val slideWidth = model.state.optJSONObject("document")?.optJSONArray("slideSize")?.optDouble(0, 960.0) ?: 960.0
        val scale = node.size.width / slideWidth
        return androidx.compose.ui.geometry.Offset(((box.getDouble(0) + box.getDouble(2) / 2) * scale).toFloat(), ((box.getDouble(1) + box.getDouble(3) / 2) * scale).toFloat())
    }

    private fun heightDp(tag: String): Float = node(tag).fetchSemanticsNode().size.height / rule.activity.resources.displayMetrics.density

    private fun imeVisible(): Boolean = androidx.core.view.ViewCompat.getRootWindowInsets(rule.activity.window.decorView)
        ?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true

    /** Every Ask Senko word Slides still shows is translated in the long and the CJK languages, placeholders included (spec §7). */
    @Test fun theAskWordsAreTranslated() {
        val app = rule.activity.application
        val names = listOf(R.string.deck_ask, R.string.deck_ask_undo_off, R.string.deck_ask_image_empty, R.string.editor_chat_minimize, R.string.office_done)
        val english = names.map(app::getString)
        for (code in listOf("de", "ru", "ja")) {
            val config = android.content.res.Configuration(app.resources.configuration).apply { setLocales(android.os.LocaleList.forLanguageTags(code)) }
            val words = app.createConfigurationContext(config)
            names.zip(english).forEach { (name, en) -> assertNotEquals("$code: ${app.resources.getResourceEntryName(name)}", en, words.getString(name)) }
            assertTrue("$code: the chip keeps its parts", words.getString(R.string.deck_ask_chip, "Title 1", 3).let { it.contains("Title 1") && it.contains("3") })
            assertEquals("$code: an unnamed object keeps its id", "#7", words.getString(R.string.deck_ask_chip_unnamed, 7))
            assertEquals("$code: the chip's count survives", "Title 1 +2", words.getString(R.string.deck_ask_chip_more, "Title 1", 2))
            assertTrue("$code: the slide number survives", words.getString(R.string.deck_slide_of, 4, 9).let { it.contains("4") && it.contains("9") })
        }
    }

    /**
     * Task 8 Step 1: the top bar opens the panel at half, empty; a send adds a slide edit while the panel collapses; Undo
     * restores the deck; closed and reopened, the panel shows the earlier messages. The chat screen's active chat is
     * untouched throughout.
     */
    @Test fun askSenkoFromTheTopBarEditsAndUndoes() {
        val project = openNew()
        script(edit("Senko"), ScriptedEditorTurns.Turn("I added a text box that says Senko."))
        val before = shapes().size
        openPanelFromTheTopBar()
        assertEquals("the panel opens at half", rule.activity.getString(R.string.editor_chat_half), detent())
        assertFalse("the top bar opens it empty", exists("slides.ask.chip"))
        assertEquals("Slide 1 of 1", model.askPanel.host?.state?.contextLine?.value)
        assertTrue("Minimize is a 48 dp target", heightDp("slides.ask.minimize") >= 47.5f)
        // The editor's Close and the panel's Minimize are told apart (ruling R5).
        rule.onNodeWithTag("office.close").assert(androidx.compose.ui.test.hasContentDescription(rule.activity.getString(R.string.common_close)))
        rule.onNodeWithTag("slides.ask.minimize").assert(androidx.compose.ui.test.hasContentDescription(rule.activity.getString(R.string.editor_chat_minimize)))
        askAndWait("Add a box that says Senko")
        assertEquals(before + 1, shapes().size)
        assertEquals("Senko edit", undoLabel())
        assertEquals("the panel collapsed while Senko edited", rule.activity.getString(R.string.editor_chat_collapsed), detent())
        // The editor's own bar stays reachable with the panel open.
        rule.onNodeWithTag("office.close").assertIsDisplayed()
        node("slides.ask.expand").performClick()
        rule.waitUntil(10_000) { exists("slides.ask.undo") }
        assertTrue("Undo is a 48 dp target", heightDp("slides.ask.undo") >= 47.5f)
        node("slides.ask.undo").performClick()
        rule.waitUntil(10_000) { shapes().size == before && !model.busy }
        assertEquals("the chat row for the deck was made by the send", true,
            runBlocking { (app as com.usesenko.app.SenkoApp).chatRepositoryOrNull?.newestSessionForDocument("slides", project.id) } != null)
        assertEquals("the chat screen's active chat is untouched", savedActive, ChatViewModelStore.activeSessionId)
        node("slides.ask.minimize").performClick()
        rule.waitUntil(5_000) { !exists("slides.ask.panel") }
        assertFalse(model.askOpen)
        openPanelFromTheTopBar()
        rule.waitUntil(10_000) { rule.onAllNodes(hasText("Add a box that says Senko", substring = true), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        assertTrue("the reopened panel has the earlier messages", chat!!.uiMessages.value.any { it.role == "user" && it.content.contains("Add a box that says Senko") })
    }

    /** S4 #16 fix round 1 M2: on a phone the slide keeps its frame while the panel opens over the strip and after it closes. */
    @Test fun thePhoneSlideKeepsItsFrameWhenThePanelOpensAndCloses() {
        openNew()
        rule.waitForIdle()
        fun slide() = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode().boundsInRoot
        val before = slide()
        openPanelFromTheTopBar()
        rule.waitForIdle()
        assertEquals("the panel opens over the strip, the slide stays", before, slide())
        node("slides.ask.minimize").performClick()
        rule.waitUntil(5_000) { !exists("slides.ask.panel") }
        rule.waitForIdle()
        assertEquals("and stays when it closes", before, slide())
    }

    /** Tablet-sized windows: the ribbon's pill opens the panel as a side column; the canvas moves over, never under it. */
    @Test fun askSenkoFromTheRibbonOpensBesideTheCanvas() {
        window("2560x1600", 320)
        openNew()
        script(ScriptedEditorTurns.Turn("Hello."))
        rule.waitUntil(10_000) { exists("office.ask") }
        rule.onNodeWithTag("office.ask").performClick()
        rule.waitUntil(10_000) { exists("slides.ask.panel") }
        waitForChat()
        assertFalse("the ribbon opens it empty", exists("slides.ask.chip"))
        assertFalse("a side column has no grabber", exists("slides.ask.grabber"))
        val panel = node("slides.ask.panel").fetchSemanticsNode().boundsInWindow
        val canvas = rule.onNodeWithTag("slides.canvas").fetchSemanticsNode().boundsInWindow
        assertTrue("beside the canvas on the trailing edge: $panel $canvas", canvas.right <= panel.left + 1f)
        val selected = rule.onNodeWithTag("office.ask").fetchSemanticsNode().config
            .getOrElseNullable(SemanticsProperties.Selected) { null }
        assertEquals("the pill reads as selected while the panel is open", true, selected)
        rule.onNodeWithTag("office.close").assertIsDisplayed()
    }

    @Test fun askSenkoFromTheCanvasMenuShowsTheChip() {
        openNew()
        script(ScriptedEditorTurns.Turn("Hello."))
        rule.onNodeWithTag("office.dock.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick()
        settle()
        rule.waitUntil(10_000) { model.selectionFormat.context != null && !exists("slides.insert") }
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput { longClick(selectedCentre()) }
        rule.waitUntil(10_000) { exists("slides.menu.asksenko") }
        rule.onNodeWithTag("slides.menu.asksenko").performClick()
        rule.waitUntil(10_000) { exists("slides.ask.chip") }
        assertTrue(model.askPanel.host?.state?.chip?.value?.label.orEmpty().contains("Slide 1"))
        assertTrue("the chip's remove is a 48 dp target", heightDp("slides.ask.chip.remove") >= 47.5f)
        node("slides.ask.chip.remove").performClick()
        rule.waitUntil(5_000) { !exists("slides.ask.chip") }
    }

    /** The largest font scale: the panel's field and Send stay above the keyboard, and a message still lands. */
    @Test fun askSenkoKeepsWorkingAtTheLargestFontScale() {
        com.usesenko.app.office.editor.shell("settings put system font_scale 2.0")
        Thread.sleep(2_500)
        openNew()
        script(edit("Senko"), ScriptedEditorTurns.Turn("Added."))
        rule.onNodeWithTag("office.ask").assertIsDisplayed()
        openPanelFromTheTopBar()
        node("slides.ask.minimize").assertIsDisplayed()
        node("slides.ask.field").performClick()
        rule.waitUntil(10_000) { imeVisible() }
        // A draft that wraps to two lines: the header gives way so Send stays above the keyboard (the screenshot pass
        // found Send under the keyboard here).
        val draft = "Add a Senko text box at the top"
        node("slides.ask.field").performTextInput(draft)
        rule.waitUntil(5_000) { chat?.inputText?.value == draft }
        rule.waitForIdle()
        Thread.sleep(500)
        val decor = rule.activity.window.decorView
        val imeTop = decor.height - (androidx.core.view.ViewCompat.getRootWindowInsets(decor)
            ?.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime())?.bottom ?: 0)
        val field = node("slides.ask.field").fetchSemanticsNode().boundsInWindow
        val sendButton = node("slides.ask.send").fetchSemanticsNode().boundsInWindow
        android.util.Log.i("SlidesAskFlow", "font 2.0 + keyboard: field $field send $sendButton keyboard top $imeTop")
        assertTrue("the field is above the keyboard: $field, keyboard at $imeTop", field.height > 0f && field.bottom <= imeTop + 1f)
        assertTrue("Send is above the keyboard: $sendButton, keyboard at $imeTop", sendButton.height > 0f && sendButton.bottom <= imeTop + 1f)
        val replies = chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0
        node("slides.ask.send").performClick()
        rule.waitUntil(30_000) {
            !answering && !model.busy && !model.askHolding && (chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0) > replies
        }
        assertEquals("Senko edit", undoLabel())
        // Senko's first edit collapsed the panel and put the keyboard away (nothing typed after the send).
        rule.waitUntil(10_000) { !imeVisible() }
        node("slides.ask.field").assertIsDisplayed()
    }

    @Test fun aPictureAndAnEditAreOneSenkoEditOnTheRealEngine() {
        openNew()
        model.askImagesOverride = ScriptedSlidesImageGenerator()
        script(ScriptedEditorTurns.Turn(tool = JSONObject().put("prompt", "A mountain"), name = SlidesAsk.IMAGE_TOOL_NAME),
            edit("Caption"), ScriptedEditorTurns.Turn("Added."))
        openPanelFromTheTopBar()
        askAndWait("Add a mountain and a caption")
        assertTrue(shapes().any { it.optString("kind") == "picture" })
        assertEquals("Senko edit", undoLabel())
        rule.runOnUiThread { model.command("edit.undo") }
        settle()
        assertFalse("one Undo takes the picture and the caption back", shapes().any { it.optString("kind") == "picture" || it.optString("text") == "Caption" })
    }

    /** Review Focus 2: Back mid-message stops Ask and squashes before the deck closes; the deck reopens with one step. */
    @Test fun closingTheDeckMidMessageSquashesFirst() {
        val project = openNew()
        askAndHold()
        // Done stays usable while Ask holds the deck (plan ruling 4): it stops Ask, waits for the squash, then closes.
        rule.onNodeWithTag("office.close").assertIsEnabled()
        rule.runOnUiThread { model.back() }
        rule.waitUntil(20_000) { !model.opened && !model.busy && !model.askHolding }
        assertNull(model.askPanel.host)
        assertFalse(model.askOpen)
        rule.runOnUiThread { model.openID(project.id) }
        rule.waitUntil(20_000) { model.opened && !model.busy }
        assertEquals("squashed before the deck closed", "Senko edit", undoLabel())
    }

    /** Task 11 review 9: Done itself while Ask holds the deck; the activity finishes and the deck reopens with one step. */
    @Test fun doneWhileAskRunsClosesAfterTheSquash() {
        val project = openNew()
        askAndHold()
        rule.onNodeWithTag("office.close").performClick()
        until(5_000, "back() to start") { model.closing || !model.opened }
        until(20_000, "the deck to close after the squash") { !model.opened && !model.busy && !model.askHolding }
        assertNull(model.askPanel.host)
        assertFalse(model.askOpen)
        onMain { model.openID(project.id) }
        until(20_000, "the deck to reopen") { model.opened && !model.busy }
        assertEquals("squashed before the deck closed", "Senko edit", undoLabel())
    }

    /** Task 11 review 1: a recreated activity keeps the panel, its host and its chat. */
    @Test fun aRecreatedEditorKeepsAsk() {
        openNew()
        script(ScriptedEditorTurns.Turn("Hello."))
        openPanelFromTheTopBar()
        val host = model.askPanel.host
        val session = model.askPanel.session
        assertNotNull(host)
        rule.activityRule.scenario.recreate()
        rule.waitUntil(10_000) { exists("slides.ask.panel") }
        assertTrue("the same host and chat, still open", model.askPanel.host === host && model.askPanel.session === session && model.askOpen)
    }

    /** Android's Back with the panel open minimizes it: the editor stays and the message goes on; stopped, what landed is one step. */
    @Test fun backWithThePanelOpenMinimizesAskAndKeepsTheEditor() {
        openNew()
        askAndHold()
        rule.runOnUiThread { rule.activity.onBackPressedDispatcher.onBackPressed() }
        rule.waitUntil(20_000) { !exists("slides.ask.panel") }
        assertTrue("the editor stays", model.opened)
        assertTrue("the message goes on", answering)
        rule.runOnUiThread { model.closeAsk() }
        rule.waitUntil(20_000) { !model.askHolding && !model.busy }
        assertFalse(answering)
        assertEquals("Senko edit", undoLabel())
    }

    /**
     * Plan ruling 4: the app going to the background is Stop, and what landed is squashed into one step before Ask lets go
     * of the deck. The process lifecycle (what the panel and DeckScreen watch) is driven directly.
     */
    @Test fun backgroundingStopsAskAndSquashes() {
        openNew()
        askAndHold()
        val process = ProcessLifecycleOwner.get().lifecycle as LifecycleRegistry
        onMain { process.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE); process.handleLifecycleEvent(Lifecycle.Event.ON_STOP) }
        try {
            until(20_000, "Ask to let go") { !model.askHolding && !model.busy }
            assertFalse(answering)
            assertFalse(model.askOpen)
            assertEquals("Senko edit", undoLabel())
        } finally {
            onMain { process.handleLifecycleEvent(Lifecycle.Event.ON_START); process.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
        }
        assertNotNull("the host stays for the reopened panel", model.askPanel.host)
        rule.runOnUiThread { model.command("edit.undo") }
        settle()
        assertTrue("one Undo takes both boxes back", shapes().none { it.optString("text") in listOf("One", "Two") })
    }

    /** Task-7 carry: Ask goes only when the editor leaves, not when a dialog or another activity covers it. */
    @Test fun aDialogOverTheEditorKeepsAsk() {
        openNew()
        script(ScriptedEditorTurns.Turn("Hello."))
        openPanelFromTheTopBar()
        val session = model.askPanel.session
        assertNotNull(session)
        rule.onNodeWithTag("office.title").performClick()
        rule.waitUntil(5_000) { exists("office.menu.name") }
        assertTrue("the panel's chat stays under the Document menu", model.askPanel.session === session && model.askOpen)
        rule.onNodeWithTag("office.menu.close").performClick()
        rule.waitUntil(5_000) { !exists("office.menu.name") }
        // The editor's own activity stopping (another activity of Senko's over it: the panel's pickers, a link's browser) runs
        // DeckActivity.onStop's suspendPlayback; the panel and its chat stay. Only the app going to the background stops Ask
        // (backgroundingStopsAskAndSquashes). ActivityScenario's CREATED leaves no activity started, which the process
        // lifecycle reads as the app in the background, so the activity's own stop is driven directly.
        onMain { model.suspendPlayback() }
        Thread.sleep(500)
        assertTrue("the editor's activity stopped, Ask stays", model.askPanel.session === session && model.askOpen && session!!.isOpen.value)
        onMain { model.suspended = false }
        rule.waitUntil(5_000) { exists("slides.ask.panel") }
    }

    /** Phone landscape: the tool panel and Ask Senko are never both up; the chat stays while the tools have the room. */
    @Test fun theToolPanelAndAskSenkoAreExclusive() {
        window("2400x1080", 420)
        openNew()
        script(ScriptedEditorTurns.Turn("Hello."))
        rule.waitUntil(10_000) { exists("office.dock.format") }
        rule.onNodeWithTag("office.dock.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        openPanelFromTheTopBar()
        rule.waitUntil(5_000) { !exists("slides.format.sheet") }
        // It keeps its room under the sheet, out of reach: only the unmerged tree still has it.
        rule.onNodeWithTag("office.dock.format").assertDoesNotExist()
        val session = model.askPanel.session
        node("slides.ask.minimize").performClick()
        rule.waitUntil(5_000) { exists("office.dock.format") }
        rule.onNodeWithTag("office.dock.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") && !exists("slides.ask.panel") }
        assertSame("the chat stays attached", session, model.askPanel.session)
        assertTrue(session!!.isOpen.value)
    }

    /** A text model is set up and usable (the chat's own lookup: the first agent-loop entry with a usable key). */
    private fun modelSetUp(senko: com.usesenko.app.SenkoApp): Boolean = runBlocking(kotlinx.coroutines.Dispatchers.IO) {
        val repository = senko.providerRepositoryOrNull ?: return@runBlocking false
        repository.agentLoopEntries(null).any { entry -> repository.instance(entry.providerInstanceId)?.let { repository.usableApiKey(it) } != null }
    }

    /**
     * No model set up (the panel's chat on the real provider path): the send's error comes with "Open AI Settings", which
     * closes the editor first (as the old card did) and opens senko://settings/providers in Senko itself (plan ruling 12;
     * Task 8 fix round 1, ported from theProviderRunnerWithNoModelShowsTheSettingsLink). Skipped where a model is set up.
     */
    @Test fun withNoModelThePanelOffersAISettings() {
        val senko = rule.activity.application as com.usesenko.app.SenkoApp
        assumeTrue("this device has a model set up", !modelSetUp(senko))
        openNew()
        openPanelFromTheTopBar()
        send("Add a box")
        rule.waitUntil(10_000) { exists("slides.ask.settings") }
        assertTrue("the settings action is a 48 dp target", heightDp("slides.ask.settings") >= 47.5f)
        rule.onNodeWithTag("slides.ask.settings").assert(hasText(rule.activity.getString(R.string.editor_ask_settings), substring = true))
        val filter = android.content.IntentFilter(android.content.Intent.ACTION_VIEW).apply { addDataScheme("senko") }
        val monitor = android.app.Instrumentation.ActivityMonitor(filter, android.app.Instrumentation.ActivityResult(0, null), true)
        InstrumentationRegistry.getInstrumentation().addMonitor(monitor)
        try {
            node("slides.ask.settings").performClick()
            until(5_000, "the settings link") { monitor.hits > 0 }
            until(20_000, "the editor to close first") { !model.opened && !model.busy }
        } finally {
            InstrumentationRegistry.getInstrumentation().removeMonitor(monitor)
        }
    }

    /** A chat-list row (EditorDocumentCatalog → DeckActivity's ask extra) opens the deck with the panel at half. */
    @Test fun aChatListRowOpensTheDeckWithThePanel() {
        settle()
        val project = model.office { officeCreate() }
        created += project
        rule.runOnUiThread { model.askWhenOpened = project.id; model.openID(project.id) }
        rule.waitUntil(20_000) { exists("slides.ask.panel") }
        waitForChat()
        assertEquals(rule.activity.getString(R.string.editor_chat_half), detent())
        assertEquals(project.id, model.askPanel.projectID)
        assertNull(model.askWhenOpened)
    }

    /**
     * On a fold the panel takes the second pane, beyond the hinge, in place of the strip and Aa; closing it gives the pane
     * back. The canvas never moves. Also run it in an RTL language, where the second pane is the left one.
     */
    @Test fun onAFoldThePanelTakesTheSecondPane() {
        openNew()
        rule.waitForIdle()
        assumeTrue("an unfolded fold: the format panel shows in the second pane", exists("slides.format.sheet"))
        script(ScriptedEditorTurns.Turn("Hello."))
        val pane = rule.onNodeWithTag("slides.format.sheet").fetchSemanticsNode().boundsInWindow
        val canvas = rule.onNodeWithTag("slides.canvas").fetchSemanticsNode().boundsInWindow
        openPanelFromTheTopBar()
        rule.waitUntil(5_000) { !exists("slides.format.sheet") }
        val panel = node("slides.ask.panel").fetchSemanticsNode().boundsInWindow
        android.util.Log.i("SlidesAskFlow", "fold: format pane $pane, canvas $canvas, panel $panel")
        assertTrue("the panel is in the second pane: $panel vs $pane", panel.left >= pane.left - 2f && panel.width > 0f)
        // Reading order: in RTL the second pane is the left one and the canvas keeps the right one.
        val rtl = rule.activity.resources.configuration.layoutDirection == android.view.View.LAYOUT_DIRECTION_RTL
        val kept = rule.onNodeWithTag("slides.canvas").fetchSemanticsNode().boundsInWindow
        assertTrue("the canvas keeps its pane: $kept (was $canvas)", kept == canvas && if (rtl) kept.left >= panel.right - 1f else kept.right <= panel.left + 1f)
        node("slides.ask.minimize").performClick()
        rule.waitUntil(5_000) { exists("slides.format.sheet") && !exists("slides.ask.panel") }
    }
}
