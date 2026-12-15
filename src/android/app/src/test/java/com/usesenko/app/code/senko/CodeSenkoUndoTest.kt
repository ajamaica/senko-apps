package com.usesenko.app.code.senko

import com.usesenko.app.code.core.CodeHunk
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeTextEdit
import com.usesenko.app.code.senko.cards.CodeApprovalCard
import com.usesenko.app.code.senko.cards.CodeCardAction
import com.usesenko.app.code.senko.cards.CodeCardRecord
import com.usesenko.app.code.senko.cards.CodeCardStore
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.editor.host.EditorToolCardRank
import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Undo's locate rule on plain strings (Phase 3 Task 8; iOS CodeCardsTests' undo cases run on the engine, and so does
 * CodeCardsDeviceTest here): a hunk is found by `before + new + after`, once, or uniquely within ±200 lines; typing inside
 * it refuses; the line-diff edits and the span edit; the visible text of an approval; the card keys per call; every
 * card button with an icon.
 */
class CodeSenkoUndoTest {
    private val fifty = (1..50).joinToString("\n") { "line$it" } + "\n"

    private fun card(vararg hunks: CodeHunk, truncated: Boolean = false) =
        CodeDiffCard("a.txt", hunks.toList(), 1, 1, truncated, 7, CodeDiffCard.State.APPLIED)

    /** Senko's "line10" → "TEN", with the engine's default context (3 lines each side). */
    private val ten = CodeHunk(oldStart = 9, newStart = 9, old = listOf("line10"), new = listOf("TEN"),
        before = listOf("line7", "line8", "line9"), after = listOf("line11", "line12", "line13"))

    private fun senkoText() = fifty.replace("line10\n", "TEN\n")

    @Test fun undoAfterUserTypingRevertsOnlySenko() {
        val typed = senkoText().replace("line40", "typed line40")
        val back = CodeSenkoUndo.reverted(card(ten), typed)!!
        val lines = back.split("\n")
        assertEquals("Senko's change is back", "line10", lines[9])
        assertEquals("the typing stays", "typed line40", lines[39])
        assertEquals(fifty.replace("line40", "typed line40"), back)
    }

    @Test fun undoInsideTypedHunkIsRefused() {
        assertNull("typed inside Senko's line", CodeSenkoUndo.reverted(card(ten), senkoText().replace("TEN", "TXEN")))
        assertNull("typed in its context", CodeSenkoUndo.reverted(card(ten), senkoText().replace("line12", "line12!")))
    }

    @Test fun undoOfDeletionHunkUsesContext() {
        val deletion = CodeHunk(9, 9, old = listOf("line10"), new = emptyList(), before = listOf("line7", "line8", "line9"),
            after = listOf("line11", "line12", "line13"))
        val now = fifty.replace("line10\n", "").replace("line40", "typed line40")
        val lines = CodeSenkoUndo.reverted(card(deletion), now)!!.split("\n")
        assertEquals("line10", lines[9])
        assertEquals("typed line40", lines[39])
        assertEquals(51, lines.size)
    }

    @Test fun repeatedBlocksAreFoundNearWhereTheyWere() {
        val block = listOf("x", "y")
        val lines = List(600) { if (it % 300 == 10) "x" else if (it % 300 == 11) "y" else "l$it" }
        assertEquals("the one within ±200 of where it was", 310, CodeSenkoUndo.locate(block, lines, 305))
        val crowded = List(100) { if (it == 10 || it == 60) "x" else if (it == 11 || it == 61) "y" else "l$it" }
        assertNull("two near: refused", CodeSenkoUndo.locate(block, crowded, 30))
        assertEquals(10, CodeSenkoUndo.locate(block, List(30) { if (it == 10) "x" else if (it == 11) "y" else "l$it" }, 25))
    }

    @Test fun truncatedCardsHaveNoHunksToFind() {
        assertNull(CodeSenkoUndo.reverted(card(truncated = true), fifty))
        assertFalse(card(truncated = true).hasHunks)
    }

    @Test fun lineEditsLeaveOtherLinesAlone() {
        val old = "a\nb\nc\nd\n"
        val lines = old.split("\n")
        val edit = CodeTextEdits.edit(lines, 1, 1, listOf("B"))!!
        assertEquals("a\nB\nc\nd\n", CodeTextEdits.apply(listOf(edit), old))
        val insert = CodeTextEdits.edit(lines, 2, 0, listOf("new"))!!
        assertEquals("a\nb\nnew\nc\nd\n", CodeTextEdits.apply(listOf(insert), old))
        val delete = CodeTextEdits.edit(lines, 1, 2, emptyList())!!
        assertEquals("a\nd\n", CodeTextEdits.apply(listOf(delete), old))
        val span = CodeTextEdits.span("hello world", "hello brave world")
        assertEquals(CodeTextEdit(CodePos(0, 6), CodePos(0, 6), "brave "), span)
        assertEquals("a😀b", CodeTextEdits.apply(listOf(CodeTextEdits.span("a😀c", "a😀b")), "a😀c"))
    }

    // What the approval card shows is what runs (the allowlist rule).

    @Test fun invisibleCharactersShowAsEscapes() {
        for ((input, shown) in listOf(
            "echo hi ‮hsup tig" to "echo hi \\u{202E}hsup tig",
            "gi​t" to "gi\\u{200B}t",
            "ls -la" to "ls\\u{00A0}-la",
            "a؀b" to "a\\u{0600}b",
            "a۝b" to "a\\u{06DD}b",
            "a𑂽b" to "a\\u{110BD}b",
            "a󠄀b" to "a\\u{E0100}b",
            "󠄀" to "\\u{E0100}",
            "a⠀b" to "a\\u{2800}b",
            "aㅤb" to "a\\u{3164}b",
            "ab" to "a\\u{E000}b",
            "ok 😀" to "ok \\u{1F600}",
            "\u0007\u001B[0m\u0085" to "\\u{0007}\\u{001B}[0m\\u{0085}",
        )) assertEquals(input, shown, CodeVisibleText.plain(input))
    }

    /** The same allowlist as the classifier (visible.rs, `char::is_alphanumeric`): other numbers and alphabetic symbols are plain. */
    @Test fun matchesTheClassifiersAllowlist() {
        for (text in listOf("x²", "Ⅻ", "½", "Ⓐ", "क", "कि", "①")) assertEquals(text, text, CodeVisibleText.plain(text))
        for ((input, shown) in listOf("a\uD82F\uDCA0" to "a\\u{1BCA0}", "a\u00AD" to "a\\u{00AD}", "\u2028" to "\\u{2028}"))
            assertEquals(input, shown, CodeVisibleText.plain(input))
    }

    @Test fun lettersDigitsAndTheirMarksArePlain() {
        for (text in listOf("echo é", "日本", "مرحبا بالعالم", "é", "١٢٣", "a\tb")) assertEquals(text, CodeVisibleText.plain(text))
    }

    @Test fun lineBreaksReturnsAndTrailingWhitespaceShow() {
        assertEquals("a\\r↵\nb", CodeVisibleText.plain("a\r\nb"))
        assertEquals("rm -rf build␠␠↵\nls␠\\t", CodeVisibleText.plain("rm -rf build  \nls \t"))
        assertEquals("the markers themselves are escaped", "x\\u{21B5}\\u{2420}\\u{1}", CodeVisibleText.plain("x↵␠\\u{1}"))
        assertTrue(CodeVisibleText.pieces("a‮b").any { it.escape && it.text == "\\u{202E}" })
    }

    /** Allow's gate: the end seen before the top (the list showing the card's bottom first) doesn't count; top then end does. */
    @Test fun allowWaitsForTheWholeCommandReadTopDown() {
        val gate = com.usesenko.app.code.senko.cards.CodeReadGate(hasCommand = true)
        assertFalse(gate.whole)
        gate.look(top = false, end = true)
        assertFalse("the end first isn't reading it", gate.whole)
        gate.look(top = true, end = false)
        assertFalse("the top alone isn't the whole command", gate.whole)
        gate.look(top = false, end = true)
        assertTrue("top, then end", gate.whole)
        val short = com.usesenko.app.code.senko.cards.CodeReadGate(hasCommand = true)
        short.look(top = true, end = true)
        assertTrue("a command on screen whole: at once", short.whole)
        assertTrue("no command (a delete): at once", com.usesenko.app.code.senko.cards.CodeReadGate(hasCommand = false).whole)
    }

    // Cards are keyed by a host-made key per call.

    @Test fun repeatedProviderIdsKeepTheirOwnCards() {
        val store = CodeCardStore(null)
        val older = store.mint("call_0", "file_edit", "s1")
        val newer = store.mint("call_0", "file_edit", "s1")
        val shell = store.mint("call_0", "shell_execute", "s1")
        assertNotEquals(older, newer)
        assertEquals("newest is rank 0", newer, store.key("call_0", "file_edit", 0))
        assertEquals(older, store.key("call_0", "file_edit", 1))
        assertEquals("another tool name is its own list", shell, store.key("call_0", "shell_execute", 0))
        assertNull(store.key("call_0", "file_edit", 2))

        val rows = listOf(EditorToolCardRank.Row("m1", "call_0", "file_edit"), EditorToolCardRank.Row("m2", "call_0", "shell_execute"),
            EditorToolCardRank.Row("m3", "call_0", "file_edit"))
        assertEquals(1, EditorToolCardRank.of(rows[0], rows))
        assertEquals(0, EditorToolCardRank.of(rows[2], rows))
        assertEquals(0, EditorToolCardRank.of(rows[1], rows))
        assertEquals("a row not listed yet is the newest", 0, EditorToolCardRank.of(EditorToolCardRank.Row("m9", "call_0", "file_edit"), rows))
    }

    @Test fun cardsPersistAndUnansweredApprovalsLoadDenied() {
        val folder = Files.createTempDirectory("cards").toFile()
        try {
            val store = CodeCardStore(folder)
            val key = store.mint("e1", "file_edit", "s1")
            store.update(key, null) { it.copy(diff = card(ten)) }
            val ask = store.mint("d1", "file_delete", "s1")
            val request = CodeApprovalRequest("d1", CodeApprovalRequest.Kind.DeleteFile("a.txt"), "a.txt", cardId = ask)
            store.update(ask, null) { it.copy(approval = CodeApprovalCard(request)) }
            store.saveTranscript("t1", "x".repeat(CodeCardStore.MAX_TRANSCRIPT_BYTES + 10))
            store.flushForTests()
            assertTrue(File(folder, "cards.json").isFile)

            val again = CodeCardStore(folder)
            assertEquals(card(ten), again.record(key)?.diff)
            assertEquals("an approval left unanswered was a no", false, again.record(ask)?.approval?.decision)
            assertEquals(CodeCardStore.MAX_TRANSCRIPT_BYTES, again.transcript("t1")?.length)
            assertEquals(key, again.key("e1", "file_edit", 0))
            val next = again.mint("e1", "file_edit", "s1")
            assertEquals("a later call stays the newest after a relaunch", next, again.key("e1", "file_edit", 0))
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test fun pruneKeepsEverythingWhenTheSessionIsUnknown() {
        val store = CodeCardStore(null)
        val mine = store.mint("a", "file_edit", "s1")
        val other = store.mint("b", "file_edit", "s0")
        store.prune(null)
        assertEquals(2, store.records.size)
        store.prune("s1")
        assertEquals(setOf(mine), store.records.keys)
        assertNull(store.record(other))
    }

    @Test fun busyIsSingleShot() {
        val store = CodeCardStore(null)
        assertTrue(store.begin("k"))
        assertFalse("a second tap does nothing", store.begin("k"))
        store.end("k")
        assertTrue(store.begin("k"))
    }

    @Test fun everyCardButtonHasIcon() {
        val ids = HashSet<String>()
        for (action in CodeCardAction.values()) {
            assertNotEquals("${action.name} has a label", 0, action.label)
            if (action.icon == null) {
                assertTrue("${action.name} uses the Senko mark", action in setOf(CodeCardAction.CHECKS_FIX, CodeCardAction.BANNER_SHOW))
            }
            assertFalse("no sparkles", action.icon?.name.orEmpty().contains("SPARKLE"))
            assertTrue("${action.id} is its own", ids.add(action.id))
        }
        assertTrue(CodeCardRecord().isEmpty)
    }
}
