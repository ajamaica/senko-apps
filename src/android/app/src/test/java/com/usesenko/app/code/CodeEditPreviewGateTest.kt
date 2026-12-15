package com.usesenko.app.code

import androidx.compose.ui.graphics.Color
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeApplyAnswer
import com.usesenko.app.code.core.CodeCodeAction
import com.usesenko.app.code.core.CodeEditPreview
import com.usesenko.app.code.core.CodeEditRefusal
import com.usesenko.app.code.core.CodeEditRefusalException
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeEditPreviewDisplay
import com.usesenko.app.code.ui.CodeEditPreviewGate
import com.usesenko.app.code.ui.message
import com.usesenko.app.code.ui.reason
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The preview sheet's gate (Phase 5 Android-C, both rename and code actions use it): Apply only after the whole list was
 * on screen, nothing unlisted, one second after the content last changed, once, by the preview's handle; a changed preview
 * is read again. And the refusal sentences, one per code. iOS twin: CodeRenameTests' gate cases.
 */
class CodeEditPreviewGateTest {
    private var now = 0L
    private fun gate() = CodeEditPreviewGate(clock = { now }, armDelayMs = 1_000, prepare = Dispatchers.Unconfined)

    private fun preview(handle: String = "p1", unlisted: Int = 0) = CodeEditPreview(handle, listOf(CodeEditPreview.File("app.py", edits = 1,
        changes = listOf(CodeEditPreview.Change(CodePos(0, 0), CodePos(0, 3), "old", "new")))), unlisted = unlisted)

    private fun shown(gate: CodeEditPreviewGate, preview: CodeEditPreview) = gate.show(preview, CodeEditPreviewDisplay.of(preview, Color.Red))

    @Test fun applyWaitsForTheListsEndAndOneSecondAfterAChange() = runBlocking {
        val gate = gate()
        shown(gate, preview())
        val v1 = gate.version
        assertFalse("first show is not a change", gate.changed)
        gate.laidOut(v1)
        now = 2_000
        assertFalse("the end was never on screen", gate.canApply(v1))
        assertEquals(CodeEditPreviewGate.Hold.ReadToEnd, gate.hold(v1))
        gate.endVisibility(true, v1)
        assertTrue(gate.canApply(v1))
        // A new preview (Try again): a new version, read again, re-armed, "this changed".
        shown(gate, preview("p2"))
        val v2 = gate.version
        assertTrue(gate.changed)
        assertFalse("the old version never applies", gate.canApply(v1))
        gate.endVisibility(true, v1)
        assertFalse("the old end marker doesn't count", gate.canApply(v2))
        gate.laidOut(v2)
        gate.endVisibility(true, v2)
        now = 2_900
        assertFalse("not a second yet", gate.canApply(v2))
        now = 3_000
        assertTrue(gate.canApply(v2))
        // A view drawn anew over it (a recreation) must be read again.
        gate.attached()
        assertFalse(gate.canApply(v2))
    }

    @Test fun anUnlistedChangeNeverApplies() {
        val gate = gate()
        shown(gate, preview(unlisted = 3))
        val v = gate.version
        gate.laidOut(v)
        gate.endVisibility(true, v)
        now = 5_000
        assertFalse(gate.canApply(v))
        assertEquals(CodeEditPreviewGate.Hold.Unlisted(3), gate.hold(v))
    }

    @Test fun doubleTapAppliesOnceByTheHandleOnly() = runBlocking {
        val gate = gate()
        shown(gate, preview("handle-9"))
        val v = gate.version
        gate.laidOut(v)
        gate.endVisibility(true, v)
        now = 1_000
        val sent = mutableListOf<String>()
        val release = CompletableDeferred<Unit>()
        val first = async(Dispatchers.Unconfined) { gate.apply(v) { handle -> sent += handle; release.await(); Result.success(CodeApplyAnswer(emptyList())) } }
        assertFalse("a second tap while the first applies does nothing", gate.apply(v) { handle -> sent += handle; Result.success(CodeApplyAnswer(emptyList())) })
        release.complete(Unit)
        assertTrue(first.await())
        assertEquals(listOf("handle-9"), sent)
        assertEquals(CodeEditPreviewGate.Phase.Applied, gate.phase)
        assertFalse("never twice", gate.canApply(v))
        // A refusal shows; the handle stays used.
        val again = gate()
        shown(again, preview("h2"))
        again.laidOut(again.version); again.endVisibility(true, again.version); now = 9_000
        assertFalse(again.apply(again.version) { Result.failure(CodeEditRefusalException(CodeEditRefusal("stale", listOf("other.py")))) })
        assertEquals(CodeEditPreviewGate.Phase.Refused(CodeEditRefusal("stale", listOf("other.py"))), again.phase)
    }

    @Test fun displayPiecesJoinToTheEscapedTextExactly() {
        val text = (0 until 95).joinToString("\n") { "line $it ‮" } + "\n"
        val pieces = CodeEditPreviewDisplay.pieces(text)
        assertEquals(3, pieces.size)
        assertEquals(text, pieces.joinToString(""))
        val preview = CodeEditPreview("h", listOf(CodeEditPreview.File("a.py", CodeEditPreview.Op.RENAME, "b‮.py", edits = 1,
            changes = listOf(CodeEditPreview.Change(CodePos(0, 0), CodePos(0, 1), "", text))), CodeEditPreview.File("c.py", edits = 0, more = true)))
        val rows = CodeEditPreviewDisplay.of(preview, Color.Red).rows
        val shown = rows.filterIsInstance<CodeEditPreviewDisplay.Row.Text>().joinToString("") { it.shown.text }
        assertEquals("never cut: the pieces are the escaped text", CodeVisibleText.annotated(text, Color.Red).text.replace("‎", ""), shown.replace("‎", ""))
        assertTrue(rows.filterIsInstance<CodeEditPreviewDisplay.Row.Side>().first().empty)
        assertTrue((rows.first() as CodeEditPreviewDisplay.Row.File).newPath!!.text.contains("\\u{202E}"))
        assertTrue(rows.any { it is CodeEditPreviewDisplay.Row.More })
    }

    /** Fix round 1 (I2): a long line is cut by characters too (≤ 2,000 per piece), never inside a pair or before a mark; joined exactly. */
    @Test fun aLongLineIsCutIntoPiecesThatJoinExactly() {
        val line = "a".repeat(4_999) + "\uD83D\uDE00" + "e\u0301".repeat(1_500) + "\u202E" + "z".repeat(3_000)
        val pieces = CodeEditPreviewDisplay.pieces(line)
        assertTrue("cut by characters (${pieces.size})", pieces.size >= 5)
        assertTrue(pieces.all { it.length <= CodeEditPreviewDisplay.CHUNK_CHARACTERS + 1 })
        assertEquals(line, pieces.joinToString(""))
        assertFalse("never inside a surrogate pair", pieces.any { Character.isLowSurrogate(it.first()) })
        assertFalse("never before a combining mark", pieces.any { Character.getType(it.first()) == Character.NON_SPACING_MARK.toInt() })
        val escaped = pieces.joinToString("") { CodeVisibleText.plain(it) }
        assertEquals("escaped piece by piece is the line escaped whole", CodeVisibleText.plain(line), escaped)
    }

    @Test fun eachRefusalShowsItsExplanation() {
        val codes = listOf("stale", "previewTruncated", "tooLarge", "deletesFiles", "linkInPath", "badPath", "outsideProject", "protectedPath",
            "applyIncomplete", "exists", "notFile", "binary", "limit", "badEdit", "busy", "badRequest", "noServer", "noEdit", "io")
        val first = codes.map { CodeEditRefusal(it).message().parts.first().res }
        assertEquals(setOf(R.string.code_edit_bad_path), setOf(CodeEditRefusal("badPath").message().parts.first().res, CodeEditRefusal("escapes").message().parts.first().res))
        assertEquals("every code its own sentence", codes.size, first.distinct().size)
        // A stale refusal naming a file with no open tab says how to update the machine's copy; with open ones, Try again.
        val closed = CodeEditRefusal("stale", listOf("other.py")).message(setOf("other.py"))
        assertEquals(listOf(R.string.code_edit_stale_paths, R.string.code_edit_stale_closed), closed.parts.map { it.res })
        assertEquals(listOf(R.string.code_edit_stale_paths, R.string.code_edit_try_again), CodeEditRefusal("stale", listOf("a.py")).message().parts.map { it.res })
        // Paths shown plain, one per line, escapes visible.
        assertEquals("a.py\nb\\u{202E}.py", CodeEditRefusal("exists", listOf("a.py", "b‮.py")).message().parts.first().args.single())
        // A command-only action says Code never runs those.
        assertEquals(R.string.code_actions_runs_command, CodeCodeAction("x", unavailable = "runsCommand").reason()!!.parts.single().res)
        assertNotEquals(null, CodeCodeAction("x", disabled = "why").reason())
    }
}
