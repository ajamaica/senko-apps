@file:OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)

package com.usesenko.app.office.sheets

import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.agent.SheetsCard
import com.usesenko.app.office.sheets.ask.SheetsAskPanel
import com.usesenko.app.office.sheets.ask.SheetsDocumentId
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.blocks.spreadsheet.SpreadsheetCard
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeTrue
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Ask Senko in the Sheets editor on the real engine and the shared chat panel (phase 3 Task 10; spec §4, §7), with the
 * panel's chat answering from a script (the DEBUG `sheetsAskFake` extra → ScriptedEditorChatProvider; no model call): the
 * cell menu opens `sheets.ask.panel` at half with the selection on the chip; a send edits the sheet through the editor
 * while the panel collapses, with no "Senko edited this sheet" note; Undo reverts it; closed and reopened, the panel shows
 * the earlier messages behind the Earlier pill; the lock blocks only the user's edits; Done, Back and the app going to the
 * background mid-message stop it first; a chat-list row opens the spreadsheet with the panel; a tablet gets the side
 * column; the largest font scale keeps the field and Send above the keyboard. Then a chat card opening the file at its
 * sheet. iOS twin: OfficeSheetsAskUITests and SheetsAskPanelTests.
 */
@RunWith(AndroidJUnit4::class)
class SheetsAskFlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val made = mutableListOf<File>()
    private val ids = mutableListOf<String>()
    private var savedActive: String? = null
    private var scenario: ActivityScenario<SheetsActivity>? = null

    @Before fun setUp() {
        requireEnglishStrings()
        documents.mkdirs()
        savedActive = ChatViewModelStore.activeSessionId
    }

    @After fun tearDown() {
        scenario?.close()
        resetWindow()
        shell("settings put system font_scale 1.0")
        idle(800)
        val chats = (context.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull
        if (chats != null) runBlocking {
            for (id in ids) {
                while (true) {
                    val row = chats.newestSessionForDocument("sheets", id) ?: break
                    chats.deleteSession(row.id)
                    onMain { ChatViewModelStore.release(row.id) }
                }
            }
        }
        made.forEach { it.delete() }
    }

    /** A workbook with 10 and 20 in B1:B2 and a second sheet, Totals. */
    private fun workbook(name: String): File {
        val bytes = runBlocking {
            SheetsEngine.create().use { engine ->
                var revision = engine.inspect().json().getLong("revision")
                fun cmd(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params).toString()
                revision = engine.run(cmd("cell.set", JSONObject().put("cell", "B1").put("input", "10")), revision).revision
                revision = engine.run(cmd("cell.set", JSONObject().put("cell", "B2").put("input", "20")), revision).revision
                engine.run(cmd("home.insertSheet", JSONObject().put("before", 1)), revision)
                val renamed = engine.inspect().json().getLong("revision")
                engine.run(cmd("sheet.rename", JSONObject().put("sheet", 1).put("name", "Totals")), renamed)
                // The first sheet opens: insertSheet made Totals the active one.
                engine.run(cmd("sheet.activate", JSONObject().put("sheet", 0)), engine.inspect().json().getLong("revision"))
                engine.save("xlsx").bytes
            }
        }
        return File(documents, name).apply { writeBytes(bytes) }.also { made += it }
    }

    private fun stored(file: File, cell: String): String? = runBlocking {
        SheetsEngine.open(file.name, file.readBytes()).use { engine ->
            val out = engine.run(JSONObject().put("id", "cell.get").put("params", JSONObject().put("sheet", 0).put("cell", cell)).toString(), engine.inspect().json().getLong("revision"))
            out.json().optJSONObject("result")?.let { r -> r.optString("input").takeIf { !r.isNull("input") } }
        }
    }

    private fun <T> onActivity(block: (SheetsActivity) -> T): T {
        var out: Result<T>? = null
        scenario!!.onActivity { out = runCatching { block(it) } }
        return out!!.getOrThrow()
    }

    private val panel: SheetsAskPanel get() = onActivity { it.askPanel }
    private val model: SheetsModel get() = onActivity { it.sheetsModel!! }
    private val chat: ChatViewModel? get() = onActivity { it.askPanel.session?.vm?.value }
    private val answering: Boolean get() = chat?.isStreaming?.value == true

    private fun launch(file: File, script: String, ask: Boolean = false) {
        ids += SheetsDocumentId.id(file)
        scenario = ActivityScenario.launch(SheetsActivity.intent(context, file, ask = ask).putExtra(SheetsActivity.EXTRA_FAKE_ASK, script))
        waitFor(15_000) { node("sheets.grid") } ?: throw AssertionError("the Sheets screen never showed")
    }

    private fun cellText(name: String): String? = node("sheets.cell.$name")?.contentDescription?.toString()
    private fun nameBox(): String? = node("sheets.namebox")?.contentDescription?.toString()
    private fun bounds(tag: String): Rect = Rect().also { (waitFor { node(tag) } ?: throw AssertionError("no $tag")).getBoundsInScreen(it) }
    private fun heightDp(tag: String): Float = bounds(tag).height() / context.resources.displayMetrics.density
    /** What TalkBack reads for the control tagged [tag]: its own description, else its content's (logged for the record). */
    private fun label(tag: String): String? {
        val target = waitFor { node(tag) } ?: return null
        fun walk(n: AccessibilityNodeInfo): String? =
            n.contentDescription?.toString() ?: n.text?.toString() ?: (0 until n.childCount).firstNotNullOfOrNull { i -> n.getChild(i)?.let(::walk) }
        android.util.Log.i("SheetsAskFlow", "$tag: $target")
        return walk(target)
    }
    private fun detent(): String? = node("sheets.ask.grabber")?.stateDescription?.toString()

    /** [text] is on screen, in any window (a message in the transcript, say). Compose answers no search by text: a walk. */
    private fun shown(text: String): Boolean {
        val automation = instrumentation.uiAutomation
        automation.clearCache()
        fun has(n: AccessibilityNodeInfo): Boolean =
            n.text?.contains(text) == true || (0 until n.childCount).any { i -> n.getChild(i)?.let(::has) == true }
        return automation.windows.mapNotNull { it.root }.any(::has)
    }

    private fun drag(x0: Float, y0: Float, x1: Float, y1: Float) {
        val start = SystemClock.uptimeMillis()
        fun send(action: Int, x: Float, y: Float, at: Long) {
            val event = MotionEvent.obtain(start, at, action, x, y, 0)
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(MotionEvent.ACTION_DOWN, x0, y0, start)
        for (i in 1..12) {
            send(MotionEvent.ACTION_MOVE, x0 + (x1 - x0) * i / 12, y0 + (y1 - y0) * i / 12, start + i * 16L)
            SystemClock.sleep(16)
        }
        send(MotionEvent.ACTION_UP, x1, y1, start + 13 * 16L)
        idle(400)
    }

    /** The panel is up and its chat attached (on the script). */
    private fun waitForChat() {
        waitFor(15_000) { node("sheets.ask.panel") } ?: throw AssertionError("no Ask Senko panel")
        waitFor(15_000) { node("sheets.ask.field")?.takeIf { chat != null && panel.session?.isOpen?.value == true } }
            ?: throw AssertionError("the panel's chat never attached")
    }

    private fun send(text: String) {
        val field = waitFor { node("sheets.ask.field") } ?: throw AssertionError("no field")
        field.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        val arguments = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, arguments)) { "the field refused the text" }
        waitFor { chat?.inputText?.value?.takeIf { it == text } } ?: throw AssertionError("the text never reached the chat")
        click("sheets.ask.send")
    }

    /** Whether the keyboard shows over the Sheets window. */
    private fun imeShown(): Boolean = onActivity {
        androidx.core.view.ViewCompat.getRootWindowInsets(it.window.decorView)?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true
    }

    /**
     * The panel's field raises the keyboard: the grid keeps its size (only the panel avoids the keyboard), so nothing
     * scrolls it; after a message Row 1 still shows. Before, the grid shrank, its reveal scrolled the selection to the
     * top, and the title rows stayed hidden after every Ask on a fold or a short, wide window.
     */
    private fun theGridIgnoresThePanelsKeyboard() {
        val grid = bounds("sheets.grid")
        assertNotNull("row 1 shows before", node("sheets.cell.A1"))
        node("sheets.ask.field")!!.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        assertNotNull("the keyboard came up", waitFor(10_000) { true.takeIf { imeShown() } })
        idle(800)
        assertEquals("the grid keeps its size under the panel's keyboard", grid, bounds("sheets.grid"))
        askAndWait("Add a total")
        idle(800)
        assertNotNull("row 1 still shows after the message", node("sheets.cell.A1"))
    }

    private fun replies(): Int = chat?.uiMessages?.value?.count { it.role == "assistant" } ?: 0

    private fun askAndWait(text: String) {
        val before = replies()
        send(text)
        waitFor(30_000) { true.takeIf { !answering && !model.askHolding && replies() > before } }
            ?: throw AssertionError("the message never finished")
        idle(400)
    }

    private fun turn(text: String, tool: JSONObject? = null, wait: Boolean = false) =
        JSONObject().put("text", text).apply { tool?.let { put("tool", it) }; if (wait) put("wait", true) }

    private fun edit(vararg cells: Pair<String, String>) = JSONObject().put("action", "edit")
        .put("commands", JSONArray(cells.map { (cell, input) -> JSONObject().put("id", "cell.set").put("params", JSONObject().put("cell", cell).put("input", input)) }).toString())

    private val sumScript = JSONArray()
        .put(turn("Adding a total under the selection. ", edit("B3" to "=SUM(B1:B2)")))
        .put(turn("Added =SUM(B1:B2) in B3: it shows 30."))
        .put(turn("B3 adds up B1 and B2."))
        .toString()

    /** Two edits, then a turn that waits until the message stops: Senko holds the sheet with both landed. */
    private val holdScript = JSONArray()
        .put(turn("", edit("C1" to "one")))
        .put(turn("", edit("C2" to "two")))
        .put(turn("", wait = true))
        .toString()

    private fun selectB1B2() {
        click("sheets.cell.B1")
        waitFor { nameBox()?.takeIf { it.endsWith("B1") } } ?: throw AssertionError("B1 isn't selected")
        idle(400)
        val b1 = bounds("sheets.cell.B1")
        val b2 = bounds("sheets.cell.B2")
        drag(b1.right - 2f, b1.bottom - 2f, b2.exactCenterX(), b2.exactCenterY())
        assertNotNull("B1:B2 is selected", waitFor { nameBox()?.takeIf { it.endsWith("B1:B2") } })
    }

    private fun holdTheSheet() {
        click("office.ask")
        waitForChat()
        send("Fill C1 and C2")
        waitFor(30_000) { true.takeIf { model.askHolding && answering && cellText("C2")?.contains("two") == true } }
            ?: throw AssertionError("Senko never held the sheet with both edits")
    }

    /**
     * Task 10 Step 1: the cell menu opens the panel at half with the selection on the chip; a send edits the sheet while the
     * panel collapses; Undo restores it; a second message, then closed and reopened, the panel shows the earlier messages
     * behind the Earlier pill. The chat screen's active chat is untouched throughout.
     */
    @Test fun askSenkoOnASelectionEditsUndoesAndKeepsItsHistory() {
        val file = workbook("Ask flow.xlsx")
        launch(file, sumScript)
        selectB1B2()
        click("sheets.cell.B1")
        if (node("sheets.menu.ask") == null) click("sheets.cell.B1")
        click("sheets.menu.ask")
        waitForChat()
        assertEquals("the panel opens at half", context.getString(R.string.editor_chat_half), detent())
        assertNotNull("the menu puts the selection on the chip", node("sheets.ask.chip"))
        assertTrue(panel.host!!.state.chip.value!!.label.endsWith("B1:B2"))
        assertTrue(panel.host!!.state.contextLine.value.endsWith("B1:B2"))
        // The editor's Close and the panel's Minimize are told apart (ruling R5), each a 48 dp target.
        assertEquals(context.getString(R.string.office_close), label("office.close"))
        assertEquals(context.getString(R.string.editor_chat_minimize), label("sheets.ask.minimize"))
        assertTrue("Minimize is a 48 dp target", heightDp("sheets.ask.minimize") >= 47.5f)
        assertTrue("Close is a 48 dp target", heightDp("office.close") >= 47.5f)

        askAndWait("Add a total under these")
        assertNotNull("B3 shows 30", waitFor(10_000) { cellText("B3")?.takeIf { it.startsWith("B3, 30") } })
        assertEquals("=SUM(B1:B2)", stored(file, "B3"))
        assertEquals("the panel collapsed while Senko edited", context.getString(R.string.editor_chat_collapsed), detent())
        assertNull("the panel's own edit has no note: its Undo is in the panel", model.senkoEdit)
        assertNull(node("sheets.senko.note"))
        assertNotNull("the editor's bar stays reachable", node("office.title"))

        click("sheets.ask.expand")
        waitFor(10_000) { node("sheets.ask.undo") } ?: throw AssertionError("no Undo")
        assertTrue("Undo is a 48 dp target", heightDp("sheets.ask.undo") >= 47.5f)
        click("sheets.ask.undo")
        assertNotNull("B3 is empty again", waitFor(10_000) { cellText("B3")?.takeIf { !it.contains("30") } })

        askAndWait("What does B3 do?")
        click("sheets.ask.minimize")
        waitFor(5_000) { true.takeIf { node("sheets.ask.panel") == null } } ?: throw AssertionError("the panel stayed")
        assertFalse(panel.isOpen)
        assertEquals("the chat screen's active chat is untouched", savedActive, ChatViewModelStore.activeSessionId)

        // Reopened from the formula bar: the same chat. At half the earlier exchange is folded behind the Earlier pill.
        click("office.ask")
        waitForChat()
        assertNull("the formula bar opens it with no chip", node("sheets.ask.chip"))
        click(waitFor(10_000) { "sheets.ask.earlier".takeIf { node(it) != null } } ?: throw AssertionError("no Earlier pill"))
        // At full the transcript still ends at the latest reply: scroll back to the first message.
        assertNotNull("the reopened panel shows the earlier messages", waitFor(15_000) {
            true.takeIf { shown("Add a total under these") }
                ?: run { node("sheets.ask.transcript")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD); idle(300); null }
        })
        assertTrue(chat!!.uiMessages.value.count { it.role == "user" } >= 2)
        scenario!!.close()
        scenario = null
        idle(1500)
        assertTrue("the file follows the Undo", stored(file, "B3").isNullOrEmpty())
    }

    /** The lock blocks only the user's edits: the Document menu, the selection and Ask stay; Undo and the formula bar wait. */
    @Test fun whileSenkoHoldsTheSheetOnlyEditsWait() {
        val file = workbook("Ask lock.xlsx")
        launch(file, holdScript)
        holdTheSheet()
        assertFalse(model.editable)
        assertTrue("the Document menu stays", node("office.title")!!.isEnabled)
        assertFalse("Undo waits", node("office.undo")!!.isEnabled)
        assertTrue("Close stays", node("office.close")!!.isEnabled)
        click("sheets.cell.E3")
        assertNotNull("selecting still works (name box ${nameBox()})", waitFor { nameBox()?.takeIf { it.endsWith("E3") } })
        assertNotNull("Stop is on screen", node("sheets.ask.stop"))
        // A side pane (the PivotTable field panel) can't take the panel's place while Senko holds the sheet.
        onActivity { it.sheetsModel!!.pivotPanelOpen = true }
        idle(600)
        assertFalse("the field panel waits", model.pivotPanelOpen)
        assertTrue("the panel and its Stop stay", panel.isOpen && node("sheets.ask.stop") != null)
        click("sheets.ask.stop")
        waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Stop never let go")
        assertTrue(model.editable)
        assertNotNull("both edits stay", cellText("C2")?.takeIf { it.contains("two") })
    }

    /**
     * Rulings on the final review: another chat's edit while the panel holds the sheet shows "Senko edited this sheet"
     * with the panel open, at the grid's top: below the formula bar, clear of the panel and its composer. Its Undo has an
     * icon and a label.
     */
    @Test fun anotherChatsEditShowsTheNoteBesideTheOpenPanel() {
        val file = workbook("Ask note.xlsx")
        launch(file, holdScript)
        holdTheSheet()
        val batch = JSONArray().put(JSONObject().put("id", "cell.set").put("params", JSONObject().put("cell", "E1").put("input", "chat").put("sheet", 0))).toString()
        val sheets = model
        runBlocking(kotlinx.coroutines.Dispatchers.Main) { sheets.agentEdit(batch, null) }
        waitFor(10_000) { node("sheets.senko.note") } ?: throw AssertionError("no note with the panel open")
        assertTrue("the panel is still open", panel.isOpen && model.askHolding)
        val note = bounds("sheets.senko.note")
        assertTrue("below the formula bar", note.top >= bounds("sheets.namebox").bottom)
        assertTrue("clear of the panel", note.bottom <= bounds("sheets.ask.panel").top)
        assertNotNull("the note's Undo", node("sheets.senko.undo"))
        click("sheets.ask.stop")
        waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Stop never let go")
    }

    /** Review Focus 2: Done mid-message stops Ask, which lets go of the sheet before the screen saves and closes. */
    @Test fun doneMidMessageStopsAskThenCloses() {
        val file = workbook("Ask done.xlsx")
        launch(file, holdScript)
        holdTheSheet()
        click("office.close")
        waitFor(20_000) { true.takeIf { scenario!!.state == Lifecycle.State.DESTROYED } } ?: throw AssertionError("the screen never closed")
        scenario = null
        idle(1500)
        assertEquals("one", stored(file, "C1"))
        assertEquals("both of Senko's edits were saved", "two", stored(file, "C2"))
    }

    /** Android's Back with the panel open puts it away as Minimize does: Senko goes on, and Ask Senko brings its Stop back. */
    @Test fun backWithThePanelOpenMinimizesAskAndKeepsTheEditor() {
        val file = workbook("Ask back.xlsx")
        launch(file, holdScript)
        holdTheSheet()
        instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
        waitFor { true.takeIf { node("sheets.ask.panel") == null } } ?: throw AssertionError("Back didn't put the panel away")
        assertNotNull("the editor stays", node("sheets.grid"))
        assertTrue("Senko goes on", panel.isMinimized && model.askHolding)
        click("office.ask")
        waitFor { node("sheets.ask.stop") } ?: throw AssertionError("no Stop")
        click("sheets.ask.stop")
        waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Stop never let go")
        assertNotNull("the host stays for Undo", panel.host)
    }

    /** Plan ruling 4: the app going to the background is Stop; the host stays, so the reopened panel offers Undo. */
    @Test fun backgroundingStopsAsk() {
        val file = workbook("Ask background.xlsx")
        launch(file, holdScript)
        holdTheSheet()
        val process = ProcessLifecycleOwner.get().lifecycle as LifecycleRegistry
        onMain { process.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE); process.handleLifecycleEvent(Lifecycle.Event.ON_STOP) }
        try {
            waitFor(20_000) { true.takeIf { !model.askHolding && !answering } } ?: throw AssertionError("Ask never let go")
            assertFalse(panel.isOpen)
        } finally {
            onMain { process.handleLifecycleEvent(Lifecycle.Event.ON_START); process.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
        }
        val host = panel.host
        assertNotNull("the host stays for the reopened panel", host)
        click("office.ask")
        waitForChat()
        assertTrue("the reopened panel offers the message's Undo", panel.host === host && host!!.canUndo)
    }

    /** A chat-list row (EditorDocumentCatalog → SheetsActivity's ask extra) opens the spreadsheet with the panel at half. */
    @Test fun aChatListRowOpensTheSpreadsheetWithThePanel() {
        val file = workbook("Ask row.xlsx")
        launch(file, sumScript, ask = true)
        waitForChat()
        assertEquals(context.getString(R.string.editor_chat_half), detent())
        assertEquals(SheetsDocumentId.id(file), panel.host!!.documentId)
        assertNull("a row opens it with no chip", node("sheets.ask.chip"))
    }

    /** Tablet-sized windows: the ribbon opens the panel as a side column; the grid moves over, never under it. */
    @Test fun theRibbonOpensASideColumnBesideTheGrid() {
        shell("wm size 2560x1600")
        shell("wm density 320")
        idle(1500)
        val file = workbook("Ask tablet.xlsx")
        launch(file, sumScript)
        assertTrue("the ribbon's Ask is a 48 dp target", heightDp("sheets.ribbon.ask") >= 47.5f)
        click("sheets.ribbon.ask")
        waitForChat()
        assertNull("the ribbon opens it with no chip", node("sheets.ask.chip"))
        assertNull("a side column has no grabber", node("sheets.ask.grabber"))
        val column = bounds("sheets.ask.panel")
        val grid = bounds("sheets.grid")
        assertTrue("beside the grid on the trailing edge: $column $grid", grid.right <= column.left + 2)
        assertNotNull("the bar stays reachable", node("office.close"))
        assertNotNull(node("office.title"))
        theGridIgnoresThePanelsKeyboard()
    }

    /**
     * A book-posture fold (a separating vertical hinge): the panel takes the pane beyond the hinge in reading order, the
     * right one in LTR and the left one in RTL, and the grid keeps the other. Run it once per app language (`cmd locale
     * set-app-locales`); skipped without such a hinge.
     */
    @Test fun onAFoldThePanelTakesThePaneBeyondTheHinge() {
        val file = workbook("Ask fold.xlsx")
        launch(file, sumScript)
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
        click("sheets.cell.B3")
        click(if (node("sheets.ribbon.ask") != null) "sheets.ribbon.ask" else "office.ask")
        waitForChat()
        idle(800)
        val panel = bounds("sheets.ask.panel")
        val grid = bounds("sheets.grid")
        android.util.Log.i("SheetsAskFlow", "fold (rtl $rtl): hinge $hinge, panel $panel, grid $grid")
        if (rtl) {
            assertTrue("the panel takes the left pane: $panel, hinge $hinge", panel.left <= 1 && panel.right <= hinge.left + 1)
            assertTrue("the grid keeps the right pane: $grid, hinge $hinge", grid.width() > 0 && grid.left >= hinge.right - 1)
        } else {
            assertTrue("the panel takes the right pane: $panel, hinge $hinge", panel.left >= hinge.right - 1)
            assertTrue("the grid keeps the left pane: $grid, hinge $hinge", grid.width() > 0 && grid.right <= hinge.left + 1)
        }
        theGridIgnoresThePanelsKeyboard()
    }

    /** The largest font scale: the panel's field and Send stay above the keyboard, and a message still lands. */
    @Test fun askSenkoKeepsWorkingAtTheLargestFontScale() {
        shell("settings put system font_scale 2.0")
        idle(2500)
        val file = workbook("Ask large.xlsx")
        launch(file, sumScript)
        click("office.ask")
        waitForChat()
        node("sheets.ask.field")!!.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        val decor = onActivity { it.window.decorView }
        fun imeTop(): Int? = onActivity {
            val insets = androidx.core.view.ViewCompat.getRootWindowInsets(decor) ?: return@onActivity null
            if (!insets.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime())) null
            else IntArray(2).also(decor::getLocationOnScreen)[1] + decor.height - insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime()).bottom
        }
        val keyboard = waitFor(10_000) { imeTop() } ?: throw AssertionError("no keyboard")
        idle(800)
        val field = bounds("sheets.ask.field")
        val sendButton = bounds("sheets.ask.send")
        android.util.Log.i("SheetsAskFlow", "font 2.0 + keyboard: field $field send $sendButton keyboard top $keyboard")
        assertTrue("the field is above the keyboard: $field, keyboard at $keyboard", field.height() > 0 && field.bottom <= keyboard + 1)
        assertTrue("Send is above the keyboard: $sendButton, keyboard at $keyboard", sendButton.height() > 0 && sendButton.bottom <= keyboard + 1)
        askAndWait("Add a total")
        assertNotNull("B3 shows 30", waitFor(10_000) { cellText("B3")?.takeIf { it.startsWith("B3, 30") } })
        // Senko's first edit collapsed the panel and put the keyboard away (nothing typed after the send).
        assertNotNull("the keyboard went", waitFor(10_000) { true.takeIf { imeTop() == null } })
    }

    /**
     * Task 9's open check on the device: the id lives in the file's own extended attribute on the app's storage (not the
     * name-derived fallback), and it survives Senko's edits, the editor's saves and a rename.
     */
    @Test fun theSpreadsheetsIdIsKeptOnTheDevicesStorage() {
        val file = workbook("Ask id.xlsx")
        val id = SheetsDocumentId.id(file)
        val raw = runCatching { String(android.system.Os.getxattr(file.path, SheetsDocumentId.ATTRIBUTE), Charsets.UTF_8) }
        android.util.Log.i("SheetsAskFlow", "xattr on ${file.path}: $raw (id $id, name id ${SheetsDocumentId.nameId(file)})")
        assertEquals("the attribute holds the id", id, raw.getOrNull())
        assertTrue("not the name-derived fallback", id != SheetsDocumentId.nameId(file))
        launch(file, sumScript)
        click("office.ask")
        waitForChat()
        askAndWait("Add a total")
        assertNotNull(waitFor(10_000) { cellText("B3")?.takeIf { it.startsWith("B3, 30") } })
        // The user's own edit, saved by the editor (an atomic replace that SheetsDocumentId.keeping stamps again).
        onActivity { it.sheetsModel!!.apply { select(0, 3); beginEdit("mine"); commit(SheetsModel.Move.NONE) } }
        idle(600)
        scenario!!.close()
        scenario = null
        idle(1500)
        assertEquals("mine", stored(file, "D1"))
        assertEquals("the id survives Senko's edit and the editor's save", id, SheetsDocumentId.stored(file))
        val renamed = File(documents, "Ask id renamed.xlsx")
        assertTrue(file.renameTo(renamed))
        made += renamed
        assertEquals("and a rename", renamed, SheetsDocumentId.fileFor(id, documents))
    }

    /** A text model is set up and usable (the chat's own lookup: the first agent-loop entry with a usable key). */
    private fun modelSetUp(senko: com.usesenko.app.SenkoApp): Boolean = runBlocking(kotlinx.coroutines.Dispatchers.IO) {
        val repository = senko.providerRepositoryOrNull ?: return@runBlocking false
        repository.agentLoopEntries(null).any { entry -> repository.instance(entry.providerInstanceId)?.let { repository.usableApiKey(it) } != null }
    }

    /**
     * No model set up (the panel's chat on the real provider path, no script): the send's error comes with "Open AI
     * Settings", which opens senko://settings/providers in Senko itself and closes the editor through Done (the workbook
     * is saved). Mirrors Slides' withNoModelThePanelOffersAISettings; skipped where a model is set up.
     */
    @Test fun withNoModelThePanelOffersAISettings() {
        val senko = context.applicationContext as com.usesenko.app.SenkoApp
        org.junit.Assume.assumeTrue("this device has a model set up",
            !modelSetUp(senko))
        val file = workbook("Ask settings.xlsx")
        ids += SheetsDocumentId.id(file)
        scenario = ActivityScenario.launch(SheetsActivity.intent(context, file))
        waitFor(15_000) { node("sheets.grid") } ?: throw AssertionError("the Sheets screen never showed")
        click("office.ask")
        waitForChat()
        send("Add a total")
        waitFor(10_000) { node("sheets.ask.settings") } ?: throw AssertionError("no Open AI Settings")
        assertTrue("the settings action is a 48 dp target", heightDp("sheets.ask.settings") >= 47.5f)
        assertEquals(context.getString(R.string.editor_ask_settings), label("sheets.ask.settings"))
        val filter = android.content.IntentFilter(android.content.Intent.ACTION_VIEW).apply { addDataScheme("senko") }
        val monitor = android.app.Instrumentation.ActivityMonitor(filter, android.app.Instrumentation.ActivityResult(0, null), true)
        instrumentation.addMonitor(monitor)
        try {
            click("sheets.ask.settings")
            waitFor(5_000) { true.takeIf { monitor.hits > 0 } } ?: throw AssertionError("the settings link never fired")
            waitFor(20_000) { true.takeIf { scenario!!.state == Lifecycle.State.DESTROYED } } ?: throw AssertionError("the editor stayed open")
            scenario = null
        } finally {
            instrumentation.removeMonitor(monitor)
        }
    }

    @Test fun aChatCardOpensTheFileAtItsSheet() {
        val file = workbook("Card flow.xlsx")
        val fence = SheetsCard.fence(SheetsCard.Card("/var/senko/shared/Documents/${file.name}", "Card flow", 2, "Totals", "B1:B2", listOf(listOf("10"), listOf("20"))))
        val body = fence.removePrefix("```spreadsheet\n").removeSuffix("\n```")
        val holder = File(context.cacheDir, "sheets-card-host").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
        made += doc
        val host = ActivityScenario.launch<OfficeEditorActivity>(OfficeEditorActivity.intent(context, doc))
        try {
            host.onActivity { (it as ComponentActivity).setContent {
                SenkoTheme(darkTheme = false) {
                    androidx.compose.foundation.layout.Box(Modifier.semantics { testTagsAsResourceId = true }) { SpreadsheetCard(body, Modifier.padding(16.dp)) }
                }
            } }
            waitFor { node("spreadsheet.card") } ?: throw AssertionError("no card")
            assertNotNull(node("spreadsheet.card.preview"))
            click("spreadsheet.card.open")
            val tab = waitFor(15_000) { node("sheets.tab.Totals")?.takeIf { it.isSelected } }
            assertNotNull("the file opens at the card's sheet", tab)
        } finally {
            host.close()
        }
        // Leave the Sheets screen the card opened.
        instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
        idle(800)
    }
}
