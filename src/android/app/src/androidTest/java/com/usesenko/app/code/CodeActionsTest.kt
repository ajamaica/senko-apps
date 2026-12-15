package com.usesenko.app.code

import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeEditPreview
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.ui.CodeActionsModel
import com.usesenko.app.code.ui.CodeCommands
import com.usesenko.app.code.ui.CodeEditPreviewDisplay
import com.usesenko.app.code.ui.CodeEditPreviewGate
import com.usesenko.app.code.ui.CodeEditPreviewWatch
import com.usesenko.app.code.ui.CodeEditorPane
import com.usesenko.app.code.ui.CodeKeys
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.codeEditPreviewItems
import com.usesenko.app.code.ui.openLightbulb
import com.usesenko.app.code.ui.startRename
import com.usesenko.app.code.ui.formatDocument
import com.usesenko.app.code.ui.startCodeActions
import com.usesenko.app.code.ui.reason
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Android-C Task 9c on the real engine (emulator-5614): Ctrl+. and the code-actions list (a command-only action
 * disabled with its reason, never run), a quick fix previewed and applied once by its handle, organize imports when the
 * server doesn't offer it, Format document (applied without a sheet only for exactly this file), and the gutter lightbulb
 * (asked once after a pause, follows scrolling, its tap asks the same range). Also the worst-case preview drawn lazily.
 * iOS twin: SenkoTests/Code/CodeActionsTests.swift, CodeEditPreviewPerfTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeActionsTest {
    @get:Rule val compose = createComposeRule()
    private val h = IntelHarness("Act")

    @After fun tearDown() = h.tearDown()

    private val seed = mapOf("app.py" to CodeNavigationTest.NAV_SEED, "other.py" to "old = 1\nprint(old)\n")

    private val actions = """[
        {"title":"Run the fake fix","kind":"quickfix","unavailable":"runsCommand"},
        {"title":"Insert missing import","kind":"quickfix","edit":"e1"}]"""

    private fun commands(model: CodeWorkspaceModel): CodeCommands = onMain {
        model.phoneTab = CodePhoneTab.CODE
        CodeCommands(model, CodeShortcutTable.shared(h.fx.context), CodeKeyboardBarLayout.shared(h.fx.context))
    }

    private fun key(commands: CodeCommands, code: Int, meta: Int = 0): Boolean = onMain {
        val now = SystemClock.uptimeMillis()
        CodeKeys.handle(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, meta), commands)
    }

    private fun onePreview(path: String = "app.py", files: String? = null) = """{"preview":"p1","fileCount":${if (files == null) 1 else 2},"editCount":1,"truncated":false,"unlisted":0,"files":[${files ?: """
        {"path":"$path","op":"edit","open":true,"edits":1,"changes":[{"start":{"line":10,"col":0},"end":{"line":10,"col":3},"old":"x=1","new":"x = 1"}]}"""}]}"""

    private fun listed(model: CodeWorkspaceModel): CodeActionsModel.Phase.List =
        waitFor(5_000) { onMain { model.codeActions?.phase as? CodeActionsModel.Phase.List } } ?: throw AssertionError("no list")

    @Test fun testCommandPeriodOpensActions() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "codeActions") actions else "null" }
        onMain { model.editor.select(listOf(CodeSel(CodePos(1, 0), CodePos(1, 5)))) }
        val commands = commands(model)
        assertTrue("Ctrl+. is Code's", key(commands, KeyEvent.KEYCODE_PERIOD, KeyEvent.META_CTRL_ON))
        val list = listed(model)
        assertEquals("choosable first", listOf("Insert missing import", "Run the fake fix"), list.actions.map { it.title })
        assertFalse("a command-only action is offered as unavailable", list.actions[1].choosable)
        assertEquals(R.string.code_actions_runs_command, list.actions[1].reason()!!.parts.single().res)
        val sent = h.fake.requests.last { IntelFake.kindOf(it) == "codeActions" }
        assertEquals("from the selection's start", """{"line":1,"col":0}""", sent["pos"].toString())
        assertEquals("to its end", """{"line":1,"col":5}""", sent["kind"]!!.jsonObject["codeActions"]!!.jsonObject["end"].toString())
        // Choosing the command-only one does nothing; there is no run.
        runBlocking(Dispatchers.Main) { model.codeActions!!.choose(list.actions[1]) }
        assertTrue(onMain { model.codeActions!!.phase } is CodeActionsModel.Phase.List)
        assertFalse(h.fake.inputs.any { it.first == CodeNative.LSP_APPLY || it.first == CodeNative.LSP_PREVIEW_EDIT })
    }

    @Test fun testQuickFixPreviewsAndAppliesOnceByTheHandle() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "codeActions") actions else "null" }
        h.fake.previewEdit = { request -> assertEquals("e1", (request["edit"] as JsonPrimitive).content); onePreview() }
        var applied = 0
        h.fake.applyEdit = { request -> applied += 1; assertEquals("p1", (request["preview"] as JsonPrimitive).content); """{"files":[]}""" }
        h.caret(model, 10, 0)
        onMain { commands(model).run(CodeCommandID.CODE_ACTIONS) }
        val sheet = onMain { model.codeActions!! }
        val fix = listed(model).actions.first()
        runBlocking(Dispatchers.Main) { sheet.choose(fix) }
        assertTrue(onMain { sheet.phase } is CodeActionsModel.Phase.Preview)
        assertFalse("not before the end was on screen", onMain { sheet.gate.canApply(sheet.gate.version) })
        onMain { sheet.gate.laidOut(sheet.gate.version); sheet.gate.endVisibility(true, sheet.gate.version) }
        Thread.sleep(1_100)
        runBlocking(Dispatchers.Main) { sheet.apply(sheet.gate.version); sheet.apply(sheet.gate.version) }
        assertEquals(1, applied)
        assertEquals(CodeActionsModel.Phase.Done, onMain { sheet.phase })
        assertTrue("nothing planned, started or stopped", h.fake.lifecycleCalls.isEmpty())
    }

    /** Fix round 1 (I1): the actions sheet goes while its Apply runs: the workspace still takes the engine's answer. */
    @Test fun testClosingTheActionsSheetMidApplyStillAbsorbsTheEdit() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "codeActions") actions else "null" }
        h.fake.previewEdit = { """{"preview":"p1","fileCount":1,"editCount":1,"truncated":false,"unlisted":0,"files":[{"path":"app.py","op":"edit","open":true,"edits":1,"changes":[{"start":{"line":0,"col":0},"end":{"line":0,"col":0},"old":"","new":"import os\n"}]}]}""" }
        val applying = java.util.concurrent.CountDownLatch(1)
        h.fake.applyEdit = {
            applying.countDown()
            Thread.sleep(800)
            val tab = onMain { model.active!! }
            val result = model.session!!.edit(tab.buffer, tab.revision, listOf(com.usesenko.app.code.core.CodeTextEdit(CodePos(0, 0), CodePos(0, 0), "import os\n")),
                com.usesenko.app.code.core.CodeOrigin.USER)
            """{"files":[{"path":"app.py","revision":${result.revision},"buffer":${tab.buffer}}]}"""
        }
        h.caret(model, 0, 0)
        compose.setContent { MaterialTheme { model.codeActions?.let { com.usesenko.app.code.ui.CodeActionsSheet(it) { model.codeActions = null } } } }
        onMain { commands(model).run(CodeCommandID.CODE_ACTIONS) }
        val sheet = onMain { model.codeActions!! }
        val fix = listed(model).actions.first()
        runBlocking(Dispatchers.Main) { sheet.choose(fix) }
        compose.waitUntil(10_000) { runCatching { compose.onNodeWithTag("code.actions.apply").assertIsEnabled() }.isSuccess }
        compose.onNodeWithTag("code.actions.apply").performClick()
        assertTrue(applying.await(5, java.util.concurrent.TimeUnit.SECONDS))
        onMain { model.codeActions = null }
        compose.waitForIdle()
        assertNotNull("the workspace took the engine's answer", waitFor(5_000) { onMain { model.editor.engineText(0).takeIf { it == "import os" } } })
        val tab = onMain { model.active!! }
        assertEquals(onMain { model.session!!.info(tab.buffer).revision }, tab.revision)
    }

    /** Fix round 1 (M1): a server that stops takes its bulb with it; one that becomes ready asks for the caret's line. */
    @Test fun testLightbulbGoesWhenItsServerStopsAndComesWhenOneStarts() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "codeActions") actions else "null" }
        h.caret(model, 10, 1)
        assertNotNull(waitFor(5_000) { onMain { model.lightbulb } })
        onMain { model.language!!.stop(9) }
        assertNotNull("the bulb went with its server", waitFor(3_000) { onMain { if (model.lightbulb == null) true else null } })
        val asked = h.fake.requests.count { IntelFake.kindOf(it) == "codeActions" }
        onMain { model.language!!.adoptRunningClientForTests(10, "pyright", h.machine) }
        assertNotNull("a server that starts asks for the caret's line, the caret unmoved", waitFor(5_000) { onMain { model.lightbulb } })
        assertTrue(h.fake.requests.count { IntelFake.kindOf(it) == "codeActions" } > asked)
    }

    /** Fix round 1 (M2): a buffer whose recovered edits wait for an answer takes no server edit from any path. */
    @Test fun testServerEditsWaitForRecoveredEdits() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "codeActions") actions else if (kind == "format") """{"edit":"f1"}""" else "null" }
        onMain { model.update(model.activeIndex!!) { it.copy(notice = com.usesenko.app.code.ui.CodeNotice.Recovered) } }
        val commands = commands(model)
        for (id in listOf(CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS, CodeCommandID.FORMAT_DOCUMENT, CodeCommandID.ORGANIZE_IMPORTS)) {
            assertFalse("$id is off", onMain { commands.canRun(id) })
        }
        // The selection menu's path goes through the same guard.
        onMain { model.startRename(); model.formatDocument(); model.startCodeActions() }
        Thread.sleep(500)
        assertNull(onMain { model.renaming })
        assertNull(onMain { model.codeActions })
        assertFalse(h.fake.kinds().any { it == "prepareRename" || it == "format" || it == "codeActions" })
        assertTrue("definitions still go", onMain { commands.canRun(CodeCommandID.GO_TO_DEFINITION) })
    }

    @Test fun testResolvedCommandOnlyActionIsRefusedNeverRun() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            when (kind) {
                "codeActions" -> """[{"title":"Fix later","kind":"quickfix","action":"a1"}]"""
                "codeActionResolve" -> """{"title":"Fix later","kind":"quickfix","unavailable":"runsCommand"}"""
                else -> "null"
            }
        }
        h.caret(model, 10, 0)
        onMain { commands(model).run(CodeCommandID.CODE_ACTIONS) }
        val sheet = onMain { model.codeActions!! }
        val only = listed(model).actions.single()
        runBlocking(Dispatchers.Main) { sheet.choose(only) }
        val refused = onMain { sheet.phase } as CodeActionsModel.Phase.Refused
        assertEquals("runsCommand", refused.code)
        assertFalse(refused.retry)
        assertFalse(h.fake.inputs.any { it.first == CodeNative.LSP_PREVIEW_EDIT })
    }

    @Test fun testOrganizeImportsDisabledWithReason() {
        val model = h.workspace(seed)
        h.fake.refuse = { kind -> if (kind == "organizeImports") CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0) else null }
        h.caret(model, 0, 0)
        val commands = commands(model)
        assertTrue("Alt+Shift+O", key(commands, KeyEvent.KEYCODE_O, KeyEvent.META_ALT_ON or KeyEvent.META_SHIFT_ON))
        val refused = waitFor(5_000) { onMain { model.codeActions?.phase as? CodeActionsModel.Phase.Refused } }!!
        assertEquals("notSupported", refused.code)
        assertEquals(R.string.code_nav_not_supported, refused.message.parts.single().res)
        assertEquals("the server's name", "Pyright", refused.message.parts.single().args.single())
    }

    @Test fun testFormatShortcutSendsTheFilesIndentAndAppliesWithoutASheet() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "format") """{"edit":"f1"}""" else "null" }
        h.fake.previewEdit = { onePreview() }
        var applied = 0
        h.fake.applyEdit = { applied += 1; """{"files":[]}""" }
        h.caret(model, 10, 0)
        val commands = commands(model)
        assertTrue("Alt+Shift+F", key(commands, KeyEvent.KEYCODE_F, KeyEvent.META_ALT_ON or KeyEvent.META_SHIFT_ON))
        assertNotNull(waitFor(5_000) { if (applied == 1) true else null })
        val sent = h.fake.requests.last { IntelFake.kindOf(it) == "format" }
        assertEquals("""{"tabSize":4,"insertSpaces":true}""", sent["kind"]!!.jsonObject["format"].toString())
        assertNull("no sheet", onMain { model.codeActions })
        assertNull(onMain { model.intelligenceNotice })
    }

    @Test fun testFormatWithAMultiFileCreateOrRenamePreviewIsRefused() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "format") """{"edit":"f1"}""" else "null" }
        var applied = 0
        h.fake.applyEdit = { applied += 1; """{"files":[]}""" }
        h.caret(model, 10, 0)
        val commands = commands(model)
        for (files in listOf(
            """{"path":"app.py","op":"edit","edits":1,"changes":[]},{"path":"other.py","op":"edit","edits":1,"changes":[]}""",
            null)) {
            h.fake.previewEdit = { if (files != null) onePreview(files = files) else onePreview(path = "other.py") }
            onMain { model.intelligenceNotice = null; commands.run(CodeCommandID.FORMAT_DOCUMENT) }
            val notice = waitFor(5_000) { onMain { model.intelligenceNotice } }
            assertEquals(R.string.code_format_beyond, notice!!.message.parts.single().res)
        }
        // Nothing to change.
        h.fake.answer = { kind, _ -> if (kind == "format") "null" else "null" }
        onMain { model.intelligenceNotice = null; commands.run(CodeCommandID.FORMAT_DOCUMENT) }
        assertEquals(R.string.code_format_nothing, waitFor(5_000) { onMain { model.intelligenceNotice } }!!.message.parts.single().res)
        assertEquals("nothing applied", 0, applied)
    }

    @Test fun testLightbulbOnDiagnosticLine() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, request ->
            if (kind == "codeActions") {
                val line = (request["pos"]!!.jsonObject["line"] as JsonPrimitive).content.toInt()
                if (line == 10) actions else """[{"title":"Run the fake fix","unavailable":"runsCommand"}]"""
            } else "null"
        }
        h.caret(model, 10, 1)
        val bulb = waitFor(5_000) { onMain { model.lightbulb } }
        assertNotNull("a line with a choosable action shows the bulb", bulb)
        assertEquals(CodeSel(CodePos(10, 0), CodePos(10, 3)), bulb!!.range)
        fun asks(line: Int) = h.fake.requests.filter { IntelFake.kindOf(it) == "codeActions" && it["pos"].toString() == """{"line":$line,"col":0}""" }
        val asked = asks(10)
        assertEquals("asked once for the line", 1, asked.size)
        assertEquals("""{"line":10,"col":3}""", asked.single()["kind"]!!.jsonObject["codeActions"]!!.jsonObject["end"].toString())
        // Moving along the same line asks nothing more.
        for (col in 0..3) h.caret(model, 10, col)
        Thread.sleep(600)
        assertEquals(1, asks(10).size)
        // A burst of caret moves over lines: one ask after the pause, for the line it rested on.
        for (line in listOf(1, 2, 3, 4, 5)) h.caret(model, line, 0)
        Thread.sleep(900)
        assertEquals("no ask for a line passed over", 0, (1..4).sumOf { asks(it).size })
        assertEquals("one ask for the line it rested on (it landed)", 1, asks(5).size)
        assertNull("a command-only line shows none", onMain { model.lightbulb })
        // The tap asks exactly the range the bulb asked.
        h.caret(model, 10, 2)
        assertNotNull(waitFor(5_000) { onMain { model.lightbulb } })
        val before = h.fake.requests.count { IntelFake.kindOf(it) == "codeActions" }
        onMain { model.openLightbulb() }
        listed(model)
        val tap = h.fake.requests.filter { IntelFake.kindOf(it) == "codeActions" }.drop(before).single()
        assertEquals("""{"line":10,"col":0}""", tap["pos"].toString())
        assertEquals("""{"line":10,"col":3}""", tap["kind"]!!.jsonObject["codeActions"]!!.jsonObject["end"].toString())
        assertTrue(h.fake.lifecycleCalls.isEmpty())
    }

    @Test fun testNoLightbulbWithoutAServer() {
        val model = h.workspace(seed, running = false)
        h.caret(model, 10, 1)
        Thread.sleep(800)
        assertNull(onMain { model.lightbulb })
        assertFalse(h.fake.calls.contains(CodeNative.LSP_REQUEST))
    }

    /** The bulb is placed in the layout pass from the editor's scroll: on its line after every scroll, gone off screen; 48 dp, clear of the numbers. */
    @Test fun testLightbulbFollowsScrolling() {
        val long = CodeNavigationTest.NAV_SEED + (0 until 200).joinToString("") { "y$it = $it\n" }
        val model = h.workspace(mapOf("app.py" to long))
        h.fake.answer = { kind, _ -> if (kind == "codeActions") actions else "null" }
        onMain { model.phoneTab = CodePhoneTab.CODE }
        compose.setContent { MaterialTheme { Box(Modifier.width(360.dp).height(600.dp)) { CodeEditorPane(model, Modifier.fillMaxSize()) } } }
        compose.waitForIdle()
        h.caret(model, 10, 1)
        assertNotNull(waitFor(5_000) { onMain { model.lightbulb } })
        compose.waitForIdle()
        val editor = model.editor
        fun bulb(): Rect = compose.onNodeWithTag("code.editor.lightbulb").getBoundsInRoot().let { Rect(it.left.value, it.top.value, it.right.value, it.bottom.value) }
        fun lineCentreDp(): Float = onMain { with(compose.density) { (10 * editor.lineHeight - editor.scrollY + editor.lineHeight / 2f).toDp().value } }
        // TalkBack (ruling 5): a node of its own, spoken with its line, that a double tap acts on (opens the list).
        compose.onNodeWithTag("code.editor.lightbulb")
            .assert(androidx.compose.ui.test.hasClickAction())
            .assert(androidx.compose.ui.test.hasContentDescription(h.fx.context.getString(com.usesenko.app.R.string.code_lightbulb_label, 11)))
        assertEquals("spoken once, by its own label", listOf(h.fx.context.getString(com.usesenko.app.R.string.code_lightbulb_label, 11)),
            compose.onNodeWithTag("code.editor.lightbulb").fetchSemanticsNode().config
                .getOrElse(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription) { emptyList() })
        compose.onNodeWithTag("code.editor.lightbulb").performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick)
        assertNotNull("the accessibility action opens the list", waitFor(5_000) { onMain { model.codeActions } })
        onMain { model.codeActions = null }
        compose.waitForIdle()
        val first = bulb()
        assertEquals("48 dp wide", 48f, first.width, 0.6f)
        assertEquals("48 dp tall", 48f, first.height, 0.6f)
        assertTrue("left of the numbers: the lane is the bulb's", onMain { editor.gutterLead } >= with(compose.density) { 47.dp.toPx() })
        // The text area stays clear of the lane, and the bulb clear of the text.
        assertTrue(onMain { with(compose.density) { editor.textLeft.toDp().value } } >= first.right)
        val text = compose.onNodeWithTag("code.editor.text").getBoundsInRoot()
        assertEquals("on its line", lineCentreDp() + text.top.value, (first.top + first.bottom) / 2f, 1f)
        // Scroll a little: it follows (no recomposition asked for).
        onMain { editor.scrollByY(with(compose.density) { 60.dp.toPx() }) }
        compose.waitForIdle()
        val moved = bulb()
        assertEquals("still on its line after a scroll", lineCentreDp() + text.top.value, (moved.top + moved.bottom) / 2f, 1f)
        assertTrue(moved.top < first.top)
        // Scroll it off screen: gone.
        onMain { editor.scrollByY(with(compose.density) { 2_000.dp.toPx() }) }
        compose.waitForIdle()
        compose.onNodeWithTag("code.editor.lightbulb").assertDoesNotExistOrNotPlaced()
    }

    /**
     * The worst case the engine lists (2,000 changes, about 4 MB): the display is prepared once off the main thread, the
     * sheet's lazy list lays out only what is on screen, scrolling stays cheap, and Apply waits for the list's real end.
     * Local figures only (emulator, debug build).
     */
    /**
     * Fix round 1 (I2): one changed line of 1 MB (minified text from a server) is cut into pieces too, so no single row lays
     * out the whole line on the main thread. Local figure only.
     */
    @Test fun aOneMegabyteLineIsDrawnInPieces() {
        val line = (0 until 1_048_576 / 10).joinToString("") { "{\"k\":${it % 10},\"v\":1}," }.take(1_048_576)
        val preview = CodeEditPreview("p", listOf(CodeEditPreview.File("min.json", edits = 1,
            changes = listOf(CodeEditPreview.Change(CodePos(0, 0), CodePos(0, 1), "x", line)))))
        val gate = CodeEditPreviewGate()
        assertTrue(runBlocking { gate.show(preview, Color.Red) })
        val longest = gate.display!!.rows.filterIsInstance<CodeEditPreviewDisplay.Row.Text>().maxOf { it.shown.length }
        val list = LazyListState()
        val start = System.nanoTime()
        compose.setContent {
            MaterialTheme { LazyColumn(Modifier.width(360.dp).height(700.dp), state = list) { codeEditPreviewItems(gate, preview, 0) } }
        }
        compose.waitForIdle()
        val firstLayoutMs = (System.nanoTime() - start) / 1e6
        val steps = ArrayList<Double>()
        repeat(30) {
            val t = System.nanoTime()
            compose.runOnUiThread { list.dispatchRawDelta(1_200f) }
            compose.waitForIdle()
            steps += (System.nanoTime() - t) / 1e6
        }
        steps.sort()
        Log.i("CodeActionsTest", "1 MB line: longest piece ${longest} chars; first layout ${"%.0f".format(firstLayoutMs)} ms; " +
            "scroll step p95 ${"%.1f".format(steps[(steps.size * 95) / 100 - 1])} ms, max ${"%.1f".format(steps.last())} ms")
        assertTrue("no row holds the whole line ($longest)", longest <= 2_100)
    }

    @Test fun worstCasePreviewOpensAndScrollsWithoutHoldingTheMainThread() {
        val piece = "x".repeat(1_000) + "\n"
        val files = (0 until 20).map { f ->
            CodeEditPreview.File("dir/file$f.py", edits = 100, changes = (0 until 100).map { c ->
                CodeEditPreview.Change(CodePos(c, 0), CodePos(c, 1), if (c % 50 == 0) "a‮b" else piece, piece + piece)
            })
        }
        val preview = CodeEditPreview("p", files)
        val gate = CodeEditPreviewGate()
        val prepareStart = System.nanoTime()
        val shown = runBlocking { gate.show(preview, Color.Red) }
        val prepareMs = (System.nanoTime() - prepareStart) / 1e6
        assertTrue(shown)
        val rows = gate.display!!.rows.size
        val list = LazyListState()
        val layoutStart = System.nanoTime()
        compose.setContent {
            MaterialTheme {
                CodeEditPreviewWatch(gate, list) {}
                LazyColumn(Modifier.width(360.dp).height(700.dp), state = list) { codeEditPreviewItems(gate, preview, 0) }
            }
        }
        compose.waitForIdle()
        val layoutMs = (System.nanoTime() - layoutStart) / 1e6
        val steps = ArrayList<Double>()
        repeat(60) {
            val start = System.nanoTime()
            compose.runOnUiThread { list.dispatchRawDelta(1_200f) }
            compose.waitForIdle()
            steps += (System.nanoTime() - start) / 1e6
        }
        steps.sort()
        Log.i("CodeActionsTest", "worst-case preview: ${preview.editCount} changes, ${rows} rows; prepare ${"%.0f".format(prepareMs)} ms off main; " +
            "first layout ${"%.0f".format(layoutMs)} ms; scroll step p95 ${"%.1f".format(steps[(steps.size * 95) / 100 - 1])} ms, max ${"%.1f".format(steps.last())} ms")
        assertFalse("not read to the end yet", gate.seenEnd)
        compose.runOnUiThread { list.requestScrollToItem(list.layoutInfo.totalItemsCount - 1) }
        compose.waitForIdle()
        assertTrue("the end marker on screen counts", gate.seenEnd)
        assertTrue("prepared under 10 s even on the emulator", prepareMs < 10_000)
    }
}

/** The bulb is either absent or not placed (its line off screen). */
private fun androidx.compose.ui.test.SemanticsNodeInteraction.assertDoesNotExistOrNotPlaced() {
    val nodes = runCatching { fetchSemanticsNode() }.getOrNull() ?: return
    assertFalse("a bulb off screen is not placed", nodes.layoutInfo.isPlaced)
}
