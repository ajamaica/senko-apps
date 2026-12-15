package com.usesenko.app.code.senko

import androidx.compose.ui.graphics.Color
import com.usesenko.app.code.core.CodeHunk
import com.usesenko.app.code.senko.cards.CodeApprovalCard
import com.usesenko.app.code.senko.cards.CodeCardStore
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.senko.cards.CodeVisibleText
import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Phase 3 final fix wave, Android: the JVM-checkable items. iOS twin: CodeFinalFixTests. */
class CodeFinalFixTest {
    private val lrm = "‎"

    /**
     * Right-to-left letters in a drawn command keep their order: each run of them (with the marks attached) is set apart
     * by left-to-right marks, so `cat א > ב` is never drawn `cat ב < א`. Only what is drawn changes: the plain text
     * (accessibility, the copy the person reads aloud) is as before.
     */
    @Test fun rightToLeftLettersInACommandKeepTheirOrder() {
        val command = "cat א > ב"
        assertEquals("cat ${lrm}א$lrm > ${lrm}ב$lrm", CodeVisibleText.annotated(command, Color.Red).text)
        assertEquals(command, CodeVisibleText.plain(command))
        // A run keeps its attached marks, Arabic and the presentation forms and the supplementary blocks count.
        assertEquals("echo ${lrm}שָׁלוֹם$lrm", CodeVisibleText.annotated("echo שָׁלוֹם", Color.Red).text)
        assertEquals("${lrm}مرحبا بالعالم$lrm", CodeVisibleText.annotated("مرحبا بالعالم", Color.Red).text.replace("$lrm $lrm", " "))
        assertEquals("a${lrm}ﭐ${lrm}b", CodeVisibleText.annotated("aﭐb", Color.Red).text)
        assertEquals("x" + lrm + "\uD802\uDD00" + lrm, CodeVisibleText.annotated("x\uD802\uDD00", Color.Red).text)
        // Left-to-right text is unchanged; an escape is never split.
        assertEquals("ls -la", CodeVisibleText.annotated("ls -la", Color.Red).text)
        assertEquals("a\\u{202E}b", CodeVisibleText.annotated("a‮b", Color.Red).text)
    }

    private val hunk = CodeHunk(oldStart = 0, newStart = 0, old = listOf("a"), new = listOf("b"), before = emptyList(), after = emptyList())
    private fun diff() = CodeDiffCard("a.txt", listOf(hunk), 1, 1, false, 1, CodeDiffCard.State.APPLIED)

    /**
     * Final I4 (iOS I7): the card store keeps the newest 500 records and the hunks of the newest 100 diff cards (the
     * older ones say their details are no longer kept, and offer Undo only while the engine's own undo lasts); records
     * in use (an unanswered approval, a pending suggestion's card, a live engine Undo, a busy card) are always kept
     * whole. The JSON is encoded on the writer thread, once a burst of changes ends, never on the caller's.
     */
    @Test fun cardStoreIsCappedAndSavedInTheBackground() {
        val folder = Files.createTempDirectory("cards-cap").toFile()
        try {
            val store = CodeCardStore(folder)
            val ask = store.mint("ask", "shell_execute", "s1")
            val request = com.usesenko.app.code.senko.CodeApprovalRequest("ask", com.usesenko.app.code.senko.CodeApprovalRequest.Kind.DeleteFile("a.txt"), "a.txt", cardId = ask)
            store.update(ask, null) { it.copy(approval = CodeApprovalCard(request)) }
            val busy = store.mint("busy", "file_edit", "s1")
            store.update(busy, null) { it.copy(diff = diff()) }
            store.begin(busy)
            val keys = (0 until 600).map { i -> store.mint("e$i", "file_edit", "s1").also { k -> store.update(k, null) { it.copy(diff = diff()) } } }
            store.flush()

            assertEquals("the newest 500 and the two in use", 502, store.records.size)
            assertTrue(store.record(ask)?.approval != null && store.record(busy)?.diff?.hunks?.isNotEmpty() == true)
            assertTrue("the oldest went", keys.take(100).none { store.record(it) != null })
            val withHunks = keys.filter { store.record(it)?.diff?.hunks?.isNotEmpty() == true }
            assertEquals("hunks for the newest 100", keys.takeLast(100), withHunks)
            val dropped = store.record(keys[200])!!.diff!!
            assertTrue(dropped.detailsDropped && dropped.hunks.isEmpty() && !dropped.hasHunks)
            assertFalse(store.record(keys.last())!!.diff!!.detailsDropped)

            assertEquals("encoded on the writer thread only", setOf("Code-cards"), store.encodeThreadsForTests.toSet())
            assertTrue("one write per burst, not per change: ${store.writesForTests.get()}", store.writesForTests.get() < 20)
            val again = CodeCardStore(folder)
            assertEquals(store.records.keys, again.records.keys)
            assertTrue(again.record(keys[200])!!.diff!!.detailsDropped)
        } finally {
            folder.deleteRecursively()
        }
    }
}
