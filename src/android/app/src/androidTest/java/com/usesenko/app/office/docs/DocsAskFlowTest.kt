package com.usesenko.app.office.docs

import android.graphics.Rect
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.EditorInfo
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.docs.ask.DocsAsk
import com.usesenko.app.office.docs.ask.DocsAskPanel
import com.usesenko.app.office.docs.ask.DocsDocumentId
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeEditorModel
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.boundsDp
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.findCanvas
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.openTools
import com.usesenko.app.office.editor.putKeyboardAway
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.selectInBlock
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.shownMarkdown
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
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
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Ask Senko in the Docs editor on WordCraft and the shared chat panel (phase 5 Task 6; spec §4, §4.8), with the panel's
 * chat answering from a script (ScriptedEditorChatProvider; the DEBUG `docsAskFake` extra runs the built-in one; no model
 * call). The bar's Ask Senko opens `docs.ask.panel` at half, with the selection on the chip when there is
 * one; a send edits the page while the panel collapses, with no "Updated by Senko" banner; while Senko
 * holds the document typing and the editor's Undo wait; the panel's Undo takes the message back; Done and the app going
 * to the background mid-message stop it, and the file keeps Senko's edits; reopened, the panel shows the earlier messages;
 * a chat-list row opens the document with the panel; a fold in book posture puts the panel beyond the hinge. iOS twin:
 * OfficeDocsAskUITests and DocsAskPanelTests.
 */
@RunWith(AndroidJUnit4::class)
class DocsAskFlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val made = mutableListOf<File>()
    private val ids = mutableListOf<String>()
    private var savedActive: String? = null
    private var scenario: ActivityScenario<OfficeEditorActivity>? = null

    @Before fun setUp() {
        requireEnglishStrings()
        documents.mkdirs()
        savedActive = ChatViewModelStore.activeSessionId
    }

    @After fun tearDown() {
        scenario?.close()
        resetWindow()
        idle(800)
        val chats = (context.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull
        if (chats != null) runBlocking {
            for (id in ids) {
                while (true) {
                    val row = chats.newestSessionForDocument("docs", id) ?: break
                    chats.deleteSession(row.id)
                    onMain { ChatViewModelStore.release(row.id) }
                }
            }
        }
        made.forEach { it.delete() }
    }

    /** A phone-sized window (the fold AVD boots unfolded, which is the page view with a side column). */
    private fun phone() {
        shell("wm size 1080x2400")
        shell("wm density 420")
        idle(1500)
    }

    private fun document(name: String, markdown: String = "Agenda\n\nNotes from the meeting"): File =
        File(documents, name).apply { writeBytes(OfficeTestAssets.docx(markdown)) }.also { made += it }

    private fun <T> onActivity(block: (OfficeEditorActivity) -> T): T {
        var out: Result<T>? = null
        scenario!!.onActivity { out = runCatching { block(it) } }
        return out!!.getOrThrow()
    }

    private val panel: DocsAskPanel get() = onActivity { it.askPanel }
    private val model: OfficeEditorModel get() = onActivity { it.shortcutModel!! }
    private val chat: ChatViewModel? get() = onActivity { it.askPanel.session?.vm?.value }
    private val answering: Boolean get() = chat?.isStreaming?.value == true
    private val canvas: DocsCanvasView get() = onActivity { findCanvas(it.window.decorView)!! }

    private fun launch(file: File, ask: Boolean = false, fake: String? = null) {
        ids += DocsDocumentId.id(file)
        val intent = OfficeEditorActivity.intent(context, file, ask = ask)
        fake?.let { intent.putExtra(OfficeEditorActivity.EXTRA_FAKE_ASK, it) }
        scenario = ActivityScenario.launch(intent)
        waitFor(15_000) {
            true.takeIf { runCatching { onActivity { a -> a.shortcutModel?.wordcraft?.let { it.isOpen && it.pages.isNotEmpty() } } }.getOrNull() == true }
        } ?: throw AssertionError("the editor never showed the document")
        idle(600)
    }

    /** The panel's chat answers from [turns] (calls without a name are `senko_docs_edit`). */
    private fun script(vararg turns: ScriptedEditorTurns.Turn) = onMain {
        panel.scriptedProvider = ScriptedEditorChatProvider(ScriptedEditorTurns(turns.toList(), delayMs = 60, defaultName = DocsAsk.TOOL_NAME), "Docs")
    }

    private fun outlineIds(): List<String> = runBlocking(Dispatchers.Main) {
        val blocks = JSONObject(model.coreSession!!.outline()).getJSONArray("blocks")
        List(blocks.length()) { blocks.getJSONObject(it).getString("id") }
    }

    private fun edit(id: String, markdown: String) = JSONObject().put("action", "edit")
        .put("ops", JSONArray().put(JSONObject().put("op", "replace").put("id", id).put("markdown", markdown)).toString())

    private fun append(markdown: String) = JSONObject().put("action", "append").put("markdown", markdown)

    /** Rewrites the first block, then says so. */
    private fun rewriteScript() = script(
        ScriptedEditorTurns.Turn("Rewriting the first line. ", edit(outlineIds()[0], "Rewritten by Senko")),
        ScriptedEditorTurns.Turn("I rewrote the first line."),
        ScriptedEditorTurns.Turn("It is shorter now."),
    )

    /** Two changes, then a turn that waits until the message stops: Senko holds the document with both landed. */
    private fun holdScript() = script(
        ScriptedEditorTurns.Turn("", edit(outlineIds()[0], "First by Senko")),
        ScriptedEditorTurns.Turn("", append("Second by Senko")),
        ScriptedEditorTurns.Turn("", waitForever = true),
    )

    private fun text(): String = runBlocking(Dispatchers.Main) { model.shownMarkdown() }
    private suspend fun onDisk(file: File): String = DocsEngine.open(file.name, file.readBytes()).use { it.markdown() }
    private fun bounds(tag: String): Rect = Rect().also { (waitFor { node(tag) } ?: throw AssertionError("no $tag")).getBoundsInScreen(it) }
    private fun detent(): String? = node("docs.ask.grabber")?.stateDescription?.toString()

    private fun shown(text: String): Boolean {
        val automation = instrumentation.uiAutomation
        automation.clearCache()
        fun has(n: AccessibilityNodeInfo): Boolean =
            n.text?.contains(text) == true || (0 until n.childCount).any { i -> n.getChild(i)?.let(::has) == true }
        return automation.windows.mapNotNull { it.root }.any(::has)
    }

    private fun waitForChat() {
        waitFor(15_000) { node("docs.ask.panel") } ?: throw AssertionError("no Ask Senko panel")
        waitFor(15_000) { node("docs.ask.field")?.takeIf { chat != null && panel.session?.isOpen?.value == true } }
            ?: throw AssertionError("the panel's chat never attached")
    }

    private fun closePanel() {
        click("docs.ask.minimize")
        waitFor(5_000) { true.takeIf { node("docs.ask.panel") == null } } ?: throw AssertionError("the panel stayed")
    }

    private fun send(text: String) {
        val field = waitFor { node("docs.ask.field") } ?: throw AssertionError("no field")
        field.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        val arguments = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, arguments)) { "the field refused the text" }
        waitFor { chat?.inputText?.value?.takeIf { it == text } } ?: throw AssertionError("the text never reached the chat")
        waitFor { node("docs.ask.send")?.takeIf { it.isEnabled } } ?: throw AssertionError("Send never came on")
        click("docs.ask.send")
    }

    private fun replies(): Int = chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0

    private fun askAndWait(text: String) {
        val before = replies()
        send(text)
        waitFor(30_000) { true.takeIf { !answering && !model.askHolding && replies() > before } }
            ?: throw AssertionError("the message never finished")
        idle(400)
    }

    private fun holdTheDocument() {
        click("office.ask")
        waitForChat()
        send("Change the first line and add a second")
        waitFor(30_000) { true.takeIf { model.askHolding && answering && text().contains("Second by Senko") } }
            ?: throw AssertionError("Senko never held the document with both changes")
    }

    private fun selectFirstLine() {
        runBlocking(Dispatchers.Main) { model.selectInBlock(0, 0, "Agenda".length) }
        idle(300)
    }

    /**
     * The bar's Ask Senko opens the panel at half; with text selected the chip has it ("Selection · 1 word"). An open tool
     * panel gives way to it.
     */
    @Test fun theBarOpensThePanelWithTheSelection() {
        phone()
        launch(document("Ask entries.docx"))
        rewriteScript()
        assertEquals(context.getString(R.string.office_ask), node("office.ask")?.contentDescription?.toString())
        click("office.ask")
        waitForChat()
        assertEquals("the panel opens at half", context.getString(R.string.editor_chat_half), detent())
        assertNull("nothing selected: no chip", node("docs.ask.chip"))
        closePanel()

        selectFirstLine()
        click("office.ask")
        waitForChat()
        assertNotNull("the selection is on the chip", waitFor { node("docs.ask.chip") })
        assertEquals("Selection · 1 word", waitFor { panel.host?.state?.chip?.value?.label })
        closePanel()

        selectFirstLine()
        openTools("format")
        click("office.ask")
        waitForChat()
        assertNotNull("the tool panel gave way", waitFor { true.takeIf { node("office.panel") == null } })
        assertNotNull("the selection is on the chip again", waitFor { node("docs.ask.chip") })
        assertEquals("the chat screen's active chat is untouched", savedActive, ChatViewModelStore.activeSessionId)
    }

    /**
     * Step 1: a send edits the page while the panel collapses, with no banner; the panel's Undo takes the whole message
     * back; closed and reopened, the panel shows the earlier messages; the file follows.
     */
    @Test fun aSendEditsThePageAndThePanelsUndoTakesItBack() {
        phone()
        val file = document("Ask send.docx")
        launch(file)
        rewriteScript()
        val before = text()
        click("office.ask")
        waitForChat()
        askAndWait("Make the first line shorter")
        assertTrue("the page shows Senko's edit: ${text()}", text().contains("Rewritten by Senko"))
        assertEquals("the panel collapsed while Senko edited", context.getString(R.string.editor_chat_collapsed), detent())
        assertNull("the panel's own edit raises no banner", node("office.editor.agentBanner"))
        assertFalse(model.showsAgentBanner)

        click("docs.ask.expand")
        waitFor(10_000) { node("docs.ask.undo") } ?: throw AssertionError("no Undo")
        click("docs.ask.undo")
        assertNotNull("one Undo takes the message back", waitFor(10_000) { true.takeIf { text() == before } })

        askAndWait("What did you change?")
        closePanel()
        assertFalse(panel.isOpen)
        click("office.ask")
        waitForChat()
        click(waitFor(10_000) { "docs.ask.earlier".takeIf { node(it) != null } } ?: throw AssertionError("no Earlier pill"))
        assertNotNull("the reopened panel shows the earlier messages", waitFor(15_000) {
            true.takeIf { shown("Make the first line shorter") }
                ?: run { node("docs.ask.transcript")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD); idle(300); null }
        })
        scenario!!.close()
        scenario = null
        idle(1500)
        assertFalse("the file follows the Undo", runBlocking { onDisk(file) }.contains("Rewritten by Senko"))
    }

    /** Step 1: while Senko holds the document typing is refused and the editor's Undo waits; Stop lets go. */
    @Test fun whileSenkoEditsTypingIsRefused() {
        phone()
        launch(document("Ask lock.docx"))
        holdScript()
        holdTheDocument()
        val held = text()
        onMain { canvas.onCreateInputConnection(EditorInfo())?.commitText("Z", 1) }
        idle(400)
        assertEquals("nothing typed landed", held, text())
        assertFalse("the editor's Undo waits", node("office.undo")!!.isEnabled)
        assertTrue("Close stays", node("office.close")!!.isEnabled)
        assertNotNull("Stop is on screen", node("docs.ask.stop"))
        click("docs.ask.stop")
        waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Stop never let go")
        assertTrue("both changes stay", text().contains("First by Senko") && text().contains("Second by Senko"))
    }

    /** Review Focus 2: Done mid-message stops Ask, which squashes and lets go before the editor saves and closes. */
    @Test fun doneMidMessageSavesAndCloses() {
        phone()
        val file = document("Ask done.docx")
        launch(file)
        holdScript()
        holdTheDocument()
        click("office.close")
        waitFor(20_000) { true.takeIf { scenario!!.state == Lifecycle.State.DESTROYED } } ?: throw AssertionError("the editor never closed")
        assertNull("no couldn't-save prompt", node("office.title"))
        scenario = null
        idle(1500)
        val saved = runBlocking { onDisk(file) }
        assertTrue("both of Senko's changes were saved: $saved", saved.contains("First by Senko") && saved.contains("Second by Senko"))
        assertEquals("the id is kept", ids.last(), DocsDocumentId.stored(file))
    }

    /** Review Focus 2: the app going to the background is Stop: the message squashes, lets go and saves; the editor stays. */
    @Test fun backgroundingMidMessageStopsSavesAndKeepsTheEditor() {
        phone()
        val file = document("Ask background.docx")
        launch(file)
        holdScript()
        holdTheDocument()
        val process = ProcessLifecycleOwner.get().lifecycle as LifecycleRegistry
        onMain { process.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE); process.handleLifecycleEvent(Lifecycle.Event.ON_STOP) }
        try {
            waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Ask never let go")
            assertFalse(panel.isOpen)
            assertNotNull("saved after the squash", waitFor(10_000) {
                true.takeIf { runBlocking { onDisk(file) }.let { it.contains("First by Senko") && it.contains("Second by Senko") } }
            })
        } finally {
            onMain { process.handleLifecycleEvent(Lifecycle.Event.ON_START); process.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
        }
        val host = panel.host
        assertNotNull("the host stays for the reopened panel", host)
        click("office.ask")
        waitForChat()
        assertTrue("the reopened panel offers the message's Undo", panel.host === host && host!!.canUndo)
    }

    private fun imeVisible(): Boolean = onActivity {
        androidx.core.view.ViewCompat.getRootWindowInsets(it.window.decorView)?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true
    }

    private fun pressBack() = onActivity { it.onBackPressedDispatcher.onBackPressed() }

    /**
     * R7 fix 1: the screen's own Back minimizes the panel and, when the page takes typing, gives it the focus and the
     * keyboard back (Draft's close did). While Senko holds the document Back minimizes it too: the message goes on, the top
     * bar's Ask Senko says Senko is working, and the keyboard stays away; Ask Senko brings the panel back with its Stop.
     */
    @Test fun backMinimizesThePanelAndTheKeyboardReturns() {
        phone()
        launch(document("Ask back.docx"))
        rewriteScript()
        click("office.ask")
        waitForChat()
        pressBack()
        waitFor(5_000) { true.takeIf { node("docs.ask.panel") == null } } ?: throw AssertionError("Back left the panel")
        assertNotNull("the page has the focus and the keyboard", waitFor(5_000) { true.takeIf { onMain { canvas.hasFocus() } && imeVisible() } })

        onActivity { a -> androidx.core.view.ViewCompat.getWindowInsetsController(a.window.decorView)?.hide(androidx.core.view.WindowInsetsCompat.Type.ime()) }
        waitFor(5_000) { true.takeIf { !imeVisible() } } ?: throw AssertionError("the keyboard stayed")
        holdScript()
        holdTheDocument()
        pressBack()
        waitFor(5_000) { true.takeIf { node("docs.ask.panel") == null } } ?: throw AssertionError("Back left the panel")
        assertTrue("Back minimized the panel", panel.isMinimized)
        assertTrue("the message goes on, Senko holding the document", answering && model.askHolding)
        assertEquals("the top bar's Ask Senko says Senko is working", context.getString(R.string.browser_ask_working),
            waitFor(5_000) { node("office.ask")?.stateDescription?.toString()?.takeIf { it.isNotEmpty() } })
        idle(1_000)
        assertFalse("no keyboard while Senko holds the document", imeVisible())
        click("office.ask")
        waitForChat()
        assertFalse(panel.isMinimized)
        click(waitFor(5_000) { "docs.ask.stop".takeIf { node(it) != null } } ?: throw AssertionError("no Stop on the brought-back panel"))
        waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Stop never let go")
    }

    /**
     * The dock is away while Ask Senko is open. With the panel minimized and Senko holding the document it is back: Format
     * and Review open to look at, their controls off; Insert and Styles wait; after Stop all of them work.
     */
    @Test fun theToolsWaitWhileSenkoHoldsTheDocument() {
        phone()
        launch(document("Ask format.docx"))
        holdScript()
        holdTheDocument()
        assertNull("no dock beside Ask Senko", node("office.dock.format"))
        closePanel()
        assertNotNull("the dock is back", waitFor(5_000) { node("office.dock.format") })
        assertFalse("Insert waits", node("office.dock.insert")!!.isEnabled)
        assertFalse("Styles waits", node("office.dock.styles")!!.isEnabled)
        openTools("format")
        assertFalse("Bold waits", node("office.format.bold")!!.isEnabled)
        click("office.ask")
        click(waitFor(5_000) { "docs.ask.stop".takeIf { node(it) != null } } ?: throw AssertionError("no Stop"))
        waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Stop never let go")
        closePanel()
        putKeyboardAway()
        assertNotNull("Insert is back", waitFor(5_000) { node("office.dock.insert")?.takeIf { it.isEnabled } })
    }

    /**
     * Share and the formats are in the Document menu, a sheet on a phone and a popover on a wide window. Ask Senko's button
     * is a 48 dp target.
     */
    @Test fun theDocumentMenuSharesAndExports() {
        phone()
        launch(document("Ask share.docx"))
        val ask = boundsDp(node("office.ask")!!)
        assertTrue("Ask Senko is 48 dp: $ask", ask.width() >= 47.5f && ask.height() >= 47.5f)
        click("office.title")
        assertNotNull("Share", waitFor { node("office.menu.share") })
        click("office.menu.export")
        assertNotNull("Export lists the formats", waitFor { node("docs.menu.exportPDF") })
        assertNotNull(node("docs.menu.exportMarkdown"))
        // The system Back goes to each menu's own window (the screen's Back would close the editor).
        shell("input keyevent 4")
        waitFor { true.takeIf { node("docs.menu.exportPDF") == null } } ?: throw AssertionError("Export stayed")
        shell("input keyevent 4")
        waitFor { true.takeIf { node("office.menu.share") == null } } ?: throw AssertionError("the menu stayed")

        shell("wm size 2560x1600")
        shell("wm density 320")
        idle(1500)
        click("office.title")
        assertNotNull("a wide window has the same menu", waitFor { node("office.menu.share") })
    }

    /** R7 fix 3: the bold-text setting (fontWeightAdjustment) never re-creates the editor while Senko may hold the document. */
    @Test fun theBoldTextSettingKeepsTheEditor() {
        val info = context.packageManager.getActivityInfo(android.content.ComponentName(context, OfficeEditorActivity::class.java), 0)
        assertTrue("configChanges has fontWeightAdjustment",
            info.configChanges and android.content.pm.ActivityInfo.CONFIG_FONT_WEIGHT_ADJUSTMENT != 0)
    }

    /**
     * Task 7 shots: the shortest landscape phone (`wm size 2100x945`, 360 dp) with the panel's keyboard up. Under the top
     * bar the sheet had no room for its composer, which went under the keyboard; it now rises over the bar while typing.
     */
    @Test fun aShortLandscapeKeepsTheComposerAboveTheKeyboard() {
        shell("wm size 2100x945")
        shell("wm density 420")
        idle(1500)
        launch(document("Ask short.docx"))
        rewriteScript()
        click("office.ask")
        waitForChat()
        click("docs.ask.field")
        waitFor(5_000) { true.takeIf { imeVisible() } } ?: throw AssertionError("no keyboard")
        idle(800)
        val keyboardTop = onActivity { a ->
            val insets = androidx.core.view.ViewCompat.getRootWindowInsets(a.window.decorView)!!
            a.window.decorView.height - insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime()).bottom
        }
        for (tag in listOf("docs.ask.field", "docs.ask.send")) {
            val box = bounds(tag)
            assertTrue("$tag whole above the keyboard: $box, keyboard top $keyboardTop", box.height() > 0 && box.bottom <= keyboardTop + 1)
        }
    }

    /**
     * Task 7 shots: Senko's edit below the fold (an append to a long document) is scrolled into view above the collapsed
     * panel, though the page doesn't have the keyboard.
     */
    @Test fun senkosEditScrollsIntoViewAboveTheCollapsedPanel() {
        phone()
        val long = (1..30).joinToString("\n\n") { "Paragraph $it of the meeting notes, long enough to wrap onto a second line on a phone." }
        launch(document("Ask reveal.docx", long))
        script(ScriptedEditorTurns.Turn("", append("Senko's closing line")), ScriptedEditorTurns.Turn("Added a closing line."))
        val before = onMain { canvas.scrollY }
        click("office.ask")
        waitForChat()
        askAndWait("Add a closing line")
        assertEquals(context.getString(R.string.editor_chat_collapsed), detent())
        idle(800)
        val after = onMain { canvas.scrollY }
        assertTrue("the page scrolled down to the edit: $before → $after", after > before + 200)
    }

    /** A message that has changed nothing yet holds nothing: with the panel minimized the tools still work. */
    @Test fun theToolsWorkWhileAMessageStreamsBeforeAnyChange() {
        phone()
        launch(document("Ask format stream.docx"))
        script(ScriptedEditorTurns.Turn("Thinking about it", waitForever = true))
        click("office.ask")
        waitForChat()
        send("Think first")
        waitFor(15_000) { true.takeIf { answering && !model.askHolding } } ?: throw AssertionError("the message never streamed")
        closePanel()
        putKeyboardAway()
        assertNotNull("Insert works", waitFor(5_000) { node("office.dock.insert")?.takeIf { it.isEnabled } })
        assertTrue("the message goes on, holding nothing", answering && !model.askHolding)
        click("office.ask")
        click(waitFor(5_000) { "docs.ask.stop".takeIf { node(it) != null } } ?: throw AssertionError("no Stop"))
        waitFor(20_000) { true.takeIf { !answering } } ?: throw AssertionError("Stop never ended the message")
    }

    /**
     * Fix round 1: on a short book-posture fold (density raised so the window is under 480 dp tall) the panel beyond the
     * hinge keeps under the top bar and ribbon while its keyboard is up; only the phone sheet rises over the bar.
     * Skipped without a separating vertical hinge (`adb emu posture 2`).
     */
    @Test fun onAShortFoldThePanelKeepsUnderTheBarWhileTyping() {
        shell("wm density 640")
        idle(1500)
        launch(document("Ask fold typing.docx"))
        rewriteScript()
        val activity = onActivity { it }
        val hinge = runBlocking {
            kotlinx.coroutines.withTimeoutOrNull(5_000) {
                androidx.window.layout.WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity).first()
            }
        }?.displayFeatures?.filterIsInstance<androidx.window.layout.FoldingFeature>()?.firstOrNull {
            it.orientation == androidx.window.layout.FoldingFeature.Orientation.VERTICAL && it.isSeparating
        }
        assumeTrue("a fold in book posture", hinge != null)
        click("office.ask")
        waitForChat()
        idle(600)
        val bar = maxOf(bounds("office.close").bottom, node("office.ribbon")?.let { n -> Rect().also(n::getBoundsInScreen).bottom } ?: 0)
        click("docs.ask.field")
        waitFor(5_000) { true.takeIf { imeVisible() } } ?: throw AssertionError("no keyboard")
        idle(800)
        val panel = bounds("docs.ask.panel")
        android.util.Log.i("DocsAskFlow", "short fold typing: bar bottom $bar, panel $panel")
        assertTrue("the panel stays under the bar: $panel, bar bottom $bar", panel.top >= bar - 1)
        assertNotNull("the bar's Ask Senko stays reachable", node("office.ask"))
    }

    /** A chat-list row (EditorDocumentCatalog → OfficeEditorActivity's ask extra) opens the document with the panel at half. */
    @Test fun aChatListRowOpensTheDocumentWithThePanel() {
        phone()
        val file = document("Ask row.docx")
        launch(file, ask = true, fake = "YES")
        waitForChat()
        assertEquals(context.getString(R.string.editor_chat_half), detent())
        assertEquals(DocsDocumentId.id(file), panel.host!!.documentId)
        assertNull("a row opens it with no chip", node("docs.ask.chip"))
        // The built-in script (docsAskFake): Senko adds a line at the end.
        askAndWait("Add next steps")
        assertTrue(text(), text().contains("Next steps from Senko"))
    }

    /** A tablet-sized window: the panel is a side column on the trailing edge and the page moves over, never under it. */
    @Test fun aWideWindowGetsTheSideColumn() {
        shell("wm size 2560x1600")
        shell("wm density 320")
        idle(1500)
        launch(document("Ask tablet.docx"))
        rewriteScript()
        click("office.ask")
        waitForChat()
        assertNull("a side column has no grabber", node("docs.ask.grabber"))
        val column = bounds("docs.ask.panel")
        val page = bounds("office.editor.page")
        assertTrue("beside the page on the trailing edge: $column $page", page.right <= column.left + 2)
        assertNotNull("the bar stays reachable", node("office.close"))
    }

    /**
     * A book-posture fold (`adb emu posture 2`, a separating vertical hinge): the panel takes the pane beyond the hinge in
     * reading order and the page keeps the other. Skipped without such a hinge.
     */
    @Test fun onAFoldThePanelTakesThePaneBeyondTheHinge() {
        launch(document("Ask fold.docx"))
        rewriteScript()
        val activity = onActivity { it }
        val hinge = runBlocking {
            kotlinx.coroutines.withTimeoutOrNull(5_000) {
                androidx.window.layout.WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity).first()
            }
        }?.displayFeatures?.filterIsInstance<androidx.window.layout.FoldingFeature>()?.firstOrNull {
            it.orientation == androidx.window.layout.FoldingFeature.Orientation.VERTICAL && it.isSeparating
        }?.bounds
        assumeTrue("a fold in book posture", hinge != null)
        hinge!!
        val rtl = onActivity { it.resources.configuration.layoutDirection == android.view.View.LAYOUT_DIRECTION_RTL }
        click("office.ask")
        waitForChat()
        idle(800)
        val column = bounds("docs.ask.panel")
        val page = bounds("office.editor.page")
        android.util.Log.i("DocsAskFlow", "fold (rtl $rtl): hinge $hinge, panel $column, page $page")
        if (rtl) {
            assertTrue("the panel takes the left pane: $column, hinge $hinge", column.left <= 1 && column.right <= hinge.left + 1)
            assertTrue("the page keeps the right pane: $page, hinge $hinge", page.width() > 0 && page.left >= hinge.right - 1)
        } else {
            assertTrue("the panel takes the right pane: $column, hinge $hinge", column.left >= hinge.right - 1)
            assertTrue("the page keeps the left pane: $page, hinge $hinge", page.width() > 0 && page.right <= hinge.left + 1)
        }
        askAndWait("Make the first line shorter")
        assertTrue(text().contains("Rewritten by Senko"))
    }
}
