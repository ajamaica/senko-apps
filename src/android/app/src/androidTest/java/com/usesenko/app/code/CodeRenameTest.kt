package com.usesenko.app.code

import android.os.SystemClock
import android.view.KeyEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeOrigin
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeTextEdit
import com.usesenko.app.code.ui.CodeCommands
import com.usesenko.app.code.ui.CodeEditPreviewGate
import com.usesenko.app.code.ui.CodeKeys
import com.usesenko.app.code.ui.CodeRenameModel
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Android-C Task 8c on the real engine (emulator-5614): F2 opens the rename sheet with the current name read from
 * the buffer; Preview asks the server and shows the engine's preview; Rename applies exactly that preview by its handle,
 * once, only after the list's end was on screen and a second passed; stale and other refusals say why and Try again asks
 * anew. The server side and the engine's preview/apply answers are scripted ([IntelFake]); the apply's buffer change is the
 * real engine's. iOS twin: SenkoTests/Code/CodeRenameTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeRenameTest {
    @get:org.junit.Rule val compose = androidx.compose.ui.test.junit4.createComposeRule()
    private val h = IntelHarness("Ren")

    @After fun tearDown() = h.tearDown()

    private val seed = mapOf("app.py" to CodeNavigationTest.NAV_SEED, "other.py" to "old = 1\nprint(old)\n")

    private fun preview(handle: String = "p1", unlisted: Int = 0) = """{"preview":"$handle","fileCount":2,"editCount":2,"truncated":false,"unlisted":$unlisted,"files":[
        {"path":"app.py","op":"edit","open":true,"edits":1,"changes":[{"start":{"line":0,"col":0},"end":{"line":0,"col":3},"old":"old","new":"renamed"}]},
        {"path":"other.py","op":"edit","open":false,"edits":1,"changes":[{"start":{"line":0,"col":0},"end":{"line":0,"col":3},"old":"old","new":"renamed"}]}]}"""

    private fun script() {
        h.fake.answer = { kind, _ ->
            when (kind) {
                "prepareRename" -> """{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":3}},"placeholder":"old‮"}"""
                "rename" -> """{"edit":"h1"}"""
                else -> "null"
            }
        }
        h.fake.previewEdit = { request -> assertEquals("h1", (request["edit"] as JsonPrimitive).content); preview() }
    }

    private fun commands(model: CodeWorkspaceModel): CodeCommands = onMain {
        model.phoneTab = CodePhoneTab.CODE
        CodeCommands(model, CodeShortcutTable.shared(h.fx.context), CodeKeyboardBarLayout.shared(h.fx.context))
    }

    private fun openRename(model: CodeWorkspaceModel): CodeRenameModel {
        val commands = commands(model)
        val now = SystemClock.uptimeMillis()
        assertTrue("F2 is Code's", onMain { CodeKeys.handle(KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_F2, 0, 0), commands) })
        val rename = assertNotNullAnd(waitFor(5_000) { onMain { model.renaming } })
        assertNotNull(waitFor(5_000) { onMain { rename.phase.takeIf { it == CodeRenameModel.Phase.Input } } })
        return rename
    }

    private fun <T> assertNotNullAnd(value: T?): T { assertNotNull(value); return value!! }

    /** What the sheet does once the person has scrolled to the list's end and a second passed. */
    private fun readToEnd(gate: CodeEditPreviewGate) {
        onMain {
            gate.laidOut(gate.version)
            gate.endVisibility(true, gate.version)
        }
        Thread.sleep(1_100)
    }

    /**
     * Ruling 6 (final fix wave; iOS twin in `CodeRenameTests.testPreviewNamesCreatesAndRenamesWithBothPaths`): a preview
     * piece is cut only on a grapheme-cluster boundary (the device's own rules): a flag, a skin-tone emoji, a joined family
     * and Hangul jamo at the 2,000-character cut stay whole in one piece, and the pieces join to the text exactly.
     */
    @Test fun testPreviewPiecesKeepGraphemeClustersWhole() {
        val clusters = listOf("\uD83C\uDDEF\uD83C\uDDF5", "\uD83D\uDC4D\uD83C\uDFFD",
            "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67", "\u1112\u1161\u11AB")
        val chunk = com.usesenko.app.code.ui.CodeEditPreviewDisplay.CHUNK_CHARACTERS
        for (cluster in clusters) for (k in 1 until cluster.length) {
            val text = "a".repeat(chunk - k) + cluster + "z".repeat(3_000)
            val pieces = com.usesenko.app.code.ui.CodeEditPreviewDisplay.pieces(text)
            assertEquals(text, pieces.joinToString(""))
            assertTrue("${cluster.map { "%04X".format(it.code) }} cut $k in stays whole", pieces.any { it.contains(cluster) })
        }
    }

    @Test fun testF2OpensRename() {
        val model = h.workspace(seed)
        script()
        h.caret(model, 0, 1)
        val rename = openRename(model)
        assertEquals("the buffer's text in the range, never the server's", "old", onMain { rename.currentName })
        assertEquals("the placeholder plain, escapes shown", "old\\u{202E}", onMain { rename.placeholder })
        assertEquals("old", onMain { rename.newName })
        assertFalse("the same name can't be previewed", onMain { rename.canPreview })
    }

    @Test fun testRenameShowsPreviewCounts() {
        val model = h.workspace(seed)
        script()
        h.caret(model, 0, 1)
        val rename = openRename(model)
        onMain { rename.newName = "new name‮" }
        runBlocking(Dispatchers.Main) { rename.requestPreview() }
        assertEquals(CodeRenameModel.Phase.Preview, onMain { rename.phase })
        val preview = onMain { rename.gate.preview!! }
        assertEquals(2, preview.fileCount)
        assertEquals(2, preview.editCount)
        val sent = h.fake.requests.last { IntelFake.kindOf(it) == "rename" }
        assertEquals("the person's text exactly", "new name‮", (sent["kind"]!!.jsonObject["rename"]!!.jsonObject["newName"] as JsonPrimitive).content)
        assertFalse("not before the end was on screen", onMain { rename.gate.canApply(rename.gate.version) })
        // Another name drops the preview.
        onMain { rename.newName = "other" }
        assertEquals(CodeRenameModel.Phase.Input, onMain { rename.phase })
        assertTrue("nothing planned, started or stopped", h.fake.lifecycleCalls.isEmpty())
    }

    @Test fun testDoubleTapAppliesOnceByTheHandleOnly() {
        val model = h.workspace(seed)
        script()
        var applies = 0
        h.fake.applyEdit = { request ->
            applies += 1
            assertEquals("the preview's handle only", setOf("preview"), request.keys)
            assertEquals("p1", (request["preview"] as JsonPrimitive).content)
            Thread.sleep(300)
            // The engine's change to the open buffer, one undo step.
            val tab = onMain { model.active!! }
            val result = model.session!!.edit(tab.buffer, tab.revision, listOf(CodeTextEdit(CodePos(0, 0), CodePos(0, 3), "renamed")), CodeOrigin.USER)
            """{"files":[{"path":"app.py","revision":${result.revision},"buffer":${tab.buffer}},{"path":"other.py","revision":0}]}"""
        }
        h.caret(model, 0, 1)
        val rename = openRename(model)
        onMain { rename.newName = "renamed" }
        runBlocking(Dispatchers.Main) { rename.requestPreview() }
        val version = onMain { rename.gate.version }
        readToEnd(rename.gate)
        assertTrue(onMain { rename.gate.canApply(version) })
        runBlocking(Dispatchers.Main) {
            val first = async { rename.apply(version) }
            val second = async { rename.apply(version) }
            first.await(); second.await()
        }
        assertEquals("one apply", 1, applies)
        assertEquals(CodeRenameModel.Phase.Done, onMain { rename.phase })
        assertTrue(h.text(model).startsWith("renamed = 1\n"))
        val tab = onMain { model.active!! }
        assertEquals("the tab took the engine's revision", tab.revision, onMain { model.session!!.info(tab.buffer).revision })
        assertTrue(tab.dirty)
        assertEquals("renamed = 1", onMain { model.editor.engineText(0) })
        onMain { model.undo() }
        assertTrue("one undo puts it back", h.text(model).startsWith("old = 1\n"))
        assertEquals(listOf(CodeNative.LSP_PREVIEW_EDIT, CodeNative.LSP_APPLY), h.fake.inputs.map { it.first })
    }

    /**
     * Ruling 7 (final fix wave): "some files were left changed" reaches the person even when the sheet was closed while the
     * apply ran (a workspace notice); with the sheet still up, the sheet says it and no second notice shows.
     */
    @Test fun testPartialApplyIsShownAfterTheSheetClosed() {
        val model = h.workspace(seed)
        script()
        h.fake.applyEdit = {
            Thread.sleep(600)
            throw CodeNative.BridgeException(CodeNative.INVALID, "applyIncomplete", "x", 0, """{"paths":["other.py"]}""")
        }
        h.caret(model, 0, 1)
        // The sheet closed while the apply runs: the workspace says it.
        val closing = openRename(model)
        onMain { closing.newName = "renamed" }
        runBlocking(Dispatchers.Main) { closing.requestPreview() }
        readToEnd(closing.gate)
        val version = onMain { closing.gate.version }
        runBlocking(Dispatchers.Main) {
            val applying = async { closing.apply(version) }
            kotlinx.coroutines.delay(200)
            model.renaming = null
            applying.await()
        }
        val notice = assertNotNullAnd(onMain { model.intelligenceNotice })
        assertEquals(com.usesenko.app.code.core.CodeCommandID.RENAME, notice.command)
        assertEquals(R.string.code_edit_incomplete, notice.message.parts.first().res)
        // The sheet still up: it says it, and no second notice shows.
        onMain { model.intelligenceNotice = null }
        val open = openRename(model)
        onMain { open.newName = "renamed" }
        runBlocking(Dispatchers.Main) { open.requestPreview() }
        readToEnd(open.gate)
        runBlocking(Dispatchers.Main) { open.apply(open.gate.version) }
        assertEquals("applyIncomplete", (onMain { open.phase } as CodeRenameModel.Phase.Refused).code)
        assertEquals(null, onMain { model.intelligenceNotice })
    }

    @Test fun testRenameStaleShowsTryAgain() {
        val model = h.workspace(seed)
        script()
        h.fake.applyEdit = { throw CodeNative.BridgeException(CodeNative.STALE, "stale", "x", 0, """{"paths":["other.py"]}""") }
        h.caret(model, 0, 1)
        val rename = openRename(model)
        onMain { rename.newName = "renamed" }
        runBlocking(Dispatchers.Main) { rename.requestPreview() }
        readToEnd(rename.gate)
        runBlocking(Dispatchers.Main) { rename.apply(rename.gate.version) }
        val refused = onMain { rename.phase } as CodeRenameModel.Phase.Refused
        assertEquals("stale", refused.code)
        assertTrue(refused.retry)
        assertEquals("other.py isn't open: how to update the machine's copy",
            listOf(R.string.code_edit_stale_paths, R.string.code_edit_stale_closed), refused.message.parts.map { it.res })
        assertTrue("nothing changed", h.text(model).startsWith("old = 1\nprint(old)\n"))
        // Try again: asked anew, a new version that says it changed.
        h.fake.previewEdit = { preview("p2") }
        val before = onMain { rename.gate.version }
        runBlocking(Dispatchers.Main) { rename.tryAgain() }
        assertEquals(CodeRenameModel.Phase.Preview, onMain { rename.phase })
        assertTrue(onMain { rename.gate.version } > before)
        assertTrue(onMain { rename.gate.changed })
        assertEquals("p2", onMain { rename.gate.preview!!.preview })
    }

    @Test fun testOutsideOrTruncatedChangesNeverApply() {
        val model = h.workspace(seed)
        script()
        h.caret(model, 0, 1)
        h.fake.answer = { kind, _ ->
            when (kind) {
                "prepareRename" -> "null"
                else -> "null"
            }
        }
        var rename = openRenameExpectingRefusal(model)
        assertEquals("nothing", (onMain { rename.phase } as CodeRenameModel.Phase.Refused).code)
        assertEquals(R.string.code_rename_nothing, (onMain { rename.phase } as CodeRenameModel.Phase.Refused).message.parts.single().res)
        onMain { model.renaming = null }
        // The server's edit reaches outside the project: not offered, said plainly.
        script()
        h.fake.answer = { kind, _ -> if (kind == "rename") """{"unavailable":"outsideProject"}""" else if (kind == "prepareRename") """{"defaultBehavior":true}""" else "null" }
        rename = openRename(model)
        assertEquals("the identifier at the caret", "old", onMain { rename.currentName })
        onMain { rename.newName = "x" }
        runBlocking(Dispatchers.Main) { rename.requestPreview() }
        val refused = onMain { rename.phase } as CodeRenameModel.Phase.Refused
        assertEquals(R.string.code_edit_outside, refused.message.parts.single().res)
        assertFalse(refused.retry)
        // A preview with unlisted changes: Rename never turns on.
        onMain { model.renaming = null }
        script()
        h.fake.previewEdit = { preview("p3", unlisted = 4) }
        rename = openRename(model)
        onMain { rename.newName = "x" }
        runBlocking(Dispatchers.Main) { rename.requestPreview() }
        readToEnd(rename.gate)
        assertFalse(onMain { rename.gate.canApply(rename.gate.version) })
        assertEquals(CodeEditPreviewGate.Hold.Unlisted(4), onMain { rename.gate.hold(rename.gate.version) })
        assertFalse(h.fake.inputs.any { it.first == CodeNative.LSP_APPLY })
    }

    private fun openRenameExpectingRefusal(model: CodeWorkspaceModel): CodeRenameModel {
        val commands = commands(model)
        onMain { commands.run(com.usesenko.app.code.core.CodeCommandID.RENAME) }
        val rename = assertNotNullAnd(waitFor(5_000) { onMain { model.renaming } })
        assertNotNull(waitFor(5_000) { onMain { rename.phase as? CodeRenameModel.Phase.Refused } })
        return rename
    }

    /**
     * Fix round 1 (I1): the sheet goes (Cancel, ✕, a swipe, Back) while its Rename is applying: the engine applies, and the
     * workspace still takes the answer (the tab shows the new text at the engine's revision). iOS twin:
     * testClosingTheSheetMidApplyStillShowsTheEnginesAnswer.
     */
    @Test fun testClosingTheSheetMidApplyStillAbsorbsTheEdit() {
        val model = h.workspace(seed)
        script()
        val applying = java.util.concurrent.CountDownLatch(1)
        h.fake.applyEdit = {
            applying.countDown()
            Thread.sleep(800)
            val tab = onMain { model.active!! }
            val result = model.session!!.edit(tab.buffer, tab.revision, listOf(CodeTextEdit(CodePos(0, 0), CodePos(0, 3), "renamed")), CodeOrigin.USER)
            """{"files":[{"path":"app.py","revision":${result.revision},"buffer":${tab.buffer}}]}"""
        }
        h.caret(model, 0, 1)
        compose.setContent { androidx.compose.material3.MaterialTheme { model.renaming?.let { com.usesenko.app.code.ui.CodeRenameSheet(it) { model.renaming = null } } } }
        val rename = openRename(model)
        onMain { rename.newName = "renamed" }
        runBlocking(Dispatchers.Main) { rename.requestPreview() }
        // The person reads the (short) list and the button arms.
        compose.waitUntil(10_000) { runCatching { compose.onNodeWithTag("code.rename.apply").assertIsEnabled() }.isSuccess }
        compose.onNodeWithTag("code.rename.apply").performClick()
        assertTrue("the apply is under way", applying.await(5, java.util.concurrent.TimeUnit.SECONDS))
        // The sheet goes mid-apply.
        onMain { model.renaming = null }
        compose.waitForIdle()
        assertNotNull("the workspace took the engine's answer", waitFor(5_000) {
            onMain { model.editor.engineText(0).takeIf { it == "renamed = 1" } }
        })
        val tab = onMain { model.active!! }
        assertEquals("at the engine's revision", onMain { model.session!!.info(tab.buffer).revision }, tab.revision)
        assertTrue(tab.dirty)
    }
}
