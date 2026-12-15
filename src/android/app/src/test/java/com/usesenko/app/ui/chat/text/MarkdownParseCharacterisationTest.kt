package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.text.MarkdownCharacterisationAdapter as A
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Block parsing, inline span building, inline math collection and fragment splitting, recorded on the
 * pre-rewrite renderer (goldens) and replayed on the current one. See [MarkdownGoldens].
 */
class MarkdownParseCharacterisationTest {

    private fun docDump(md: String): String = buildString {
        val nodes = A.blocks(md)
        append("## blocks\n").append(MarkdownDump.blocks(nodes))
        append("## inline\n")
        for (t in MarkdownDump.inlineTexts(nodes)) {
            append("- ").append(MarkdownDump.quote(t)).append('\n')
            append(MarkdownDump.annotated(A.inline(t)).prependIndent("    ")).append('\n')
            val math = A.mathLatex(t)
            if (math.isNotEmpty()) {
                append("    math=").append(math.joinToString(" | ") { MarkdownDump.quote(it) }).append('\n')
                for (latex in math) {
                    val (w, h) = A.estimate(latex, 16f)
                    append("    size ").append(MarkdownDump.quote(latex)).append(" w=").append(w).append(" h=").append(h).append('\n')
                }
            }
        }
        append("## fragments\n")
        val fragments = A.split(md)
        for (f in fragments) append("- ").append(MarkdownDump.quote(f)).append('\n')
        append("## coalesced(2000)\n")
        for (f in A.coalesce(fragments, 2000)) append("- ").append(MarkdownDump.quote(f)).append('\n')
        append("## coalesced(40)\n")
        for (f in A.coalesce(fragments, 40)) append("- ").append(MarkdownDump.quote(f)).append('\n')
        append("## safeSplit=").append(A.safeSplit(md)).append('\n')
    }

    @Test
    fun `every corpus document parses as before`() {
        val failures = mutableListOf<String>()
        for ((name, md) in MarkdownCorpus.docs) {
            try {
                MarkdownGoldens.check("doc-$name", docDump(md))
            } catch (e: AssertionError) {
                failures += name
            }
        }
        assertTrue("documents that differ: $failures", failures.isEmpty())
    }

    @Test
    fun `inline-only inputs span as before`() {
        val out = buildString {
            for (t in MarkdownCorpus.inlineOnly) {
                append("- ").append(MarkdownDump.quote(t)).append('\n')
                append(MarkdownDump.annotated(A.inline(t)).prependIndent("    ")).append('\n')
                append("    math=").append(A.mathLatex(t).joinToString(" | ") { MarkdownDump.quote(it) }).append('\n')
                append("    safeSplit=").append(A.safeSplit(t)).append('\n')
            }
        }
        MarkdownGoldens.check("inline-only", out)
    }

    /**
     * The live tail is parsed after every flush, so every prefix of a reply is a state the user sees.
     * One line per prefix: its length and a hash of the full parse + span dump.
     */
    @Test
    fun `every streaming prefix parses as before`() {
        val failures = mutableListOf<String>()
        for (name in MarkdownCorpus.streamingDocs) {
            val md = MarkdownCorpus.docs.getValue(name)
            val out = buildString {
                for (len in 1..md.length) {
                    val prefix = md.substring(0, len)
                    // A prefix ending in "##" (a heading still arriving) is a `#tag` line: the parser
                    // never finishes it (see the existing-bug test below); the live path cancels it.
                    val nodes = A.blocksWithin(prefix, 2_000)
                    if (nodes == null) {
                        append(len).append(" HANG\n")
                        continue
                    }
                    val spans = MarkdownDump.inlineTexts(nodes).joinToString("\n") { MarkdownDump.annotated(A.inline(it)) }
                    val frags = A.split(prefix).joinToString("\u0001")
                    append(len).append(' ')
                        .append(MarkdownGoldens.sha(MarkdownDump.blocks(nodes))).append(' ')
                        .append(MarkdownGoldens.sha(spans)).append(' ')
                        .append(MarkdownGoldens.sha(frags)).append('\n')
                }
            }
            try {
                MarkdownGoldens.check("stream-$name", out)
            } catch (e: AssertionError) {
                failures += name
            }
        }
        assertTrue("streams that differ: $failures", failures.isEmpty())
    }

    /**
     * The live-tail shortcut (closed prefix parsed once, open suffix re-parsed) must equal a full parse at
     * every length, or the streaming text would flicker between two stylings.
     */
    @Test
    fun `incremental live-tail parse equals the full parse at every prefix`() {
        val docs = listOf("long-paragraph-multiline", "long-line", "latex-inline", "emphasis")
        for (name in docs) {
            val md = MarkdownCorpus.docs.getValue(name)
            var len = 1
            while (len <= md.length) {
                val prefix = md.substring(0, len)
                assertEquals("$name@$len inline", MarkdownDump.annotated(A.inline(prefix)), MarkdownDump.annotated(A.inlineIncremental(prefix)))
                assertEquals("$name@$len math", A.mathLatex(prefix), A.mathLatexIncremental(prefix))
                len += if (len < 1_600) 97 else 13
            }
        }
    }

    @Test
    fun `streaming throttle tiers`() {
        val lens = listOf(0, 1, 499, 500, 1_999, 2_000, 31_999, 32_000, 63_999, 64_000, 127_999, 128_000, 1_000_000)
        assertEquals(
            listOf(200L, 200L, 200L, 300L, 300L, 500L, 500L, 1_000L, 1_000L, 1_500L, 1_500L, 2_000L, 2_000L),
            lens.map { A.throttleMs(it) },
        )
    }

    @Test
    fun `media file names and durations`() {
        assertEquals("song one.mp3", A.filenameFromUrl("senko://attachments/song%20one.mp3"))
        assertEquals("foo#China.mp4", A.filenameFromUrl("senko://attachments/foo%23China.mp4?x=1"))
        assertEquals("a#b.mp4", A.filenameFromUrl("/tmp/a#b.mp4"))
        assertEquals("bad%zz.mp3", A.filenameFromUrl("x/bad%zz.mp3"))
        assertEquals("plain", A.filenameFromUrl("plain"))
        assertEquals(listOf("0:00", "0:00", "0:00", "0:01", "1:01", "61:01"), listOf(-5, 0, 999, 1_000, 61_000, 3_661_000).map { A.formatMs(it) })
    }

    /**
     * Pins an existing hang (not fixed in this slice): a line that starts with `#` but is not a heading
     * (`#tag`, `#Title`) makes the paragraph rule break before consuming anything, so the parser never
     * advances. The suspend parse only stops because its cancellation check fires.
     */
    @Test
    fun `a hash line that is not a heading never finishes parsing (existing bug)`() {
        assertFalse(A.parseTerminates("#tag", 300))
        assertFalse(A.parseTerminates("text\n#Title\nmore", 300))
        assertTrue(A.parseTerminates("# Title\n#\ntext", 2_000))
    }
}
