package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.text.MarkdownCharacterisationAdapter as A
import org.junit.Test

/**
 * Which ranges of the streaming tail fade in, recorded on the pre-rewrite fade controller. Timing is
 * observed only at its extremes here (far past = still invisible, far future = done); the curve
 * itself is pinned by FadeTimelineTest on the new pure type.
 */
class FadeCharacterisationTest {

    @Test
    fun `fade ranges follow the stream as before`() {
        val out = StringBuilder()
        fun step(probe: A.FadeProbe, label: String, text: String) {
            probe.ingest(text)
            out.append(label).append(" ingest ").append(MarkdownDump.quote(text)).append(" active=").append(probe.hasActive).append('\n')
            out.append(probe.overlayDump(text).prependIndent("    ")).append('\n')
        }

        A.fade().also { p ->
            step(p, "a", "")
            step(p, "a", "Hello")
            step(p, "a", "Hello")
            step(p, "a", "Hello world, this")
            step(p, "a", "Hello world, this   ")
            step(p, "a", "Hello world, this   is\nnew\tline")
            p.tickFarPast()
            out.append("after far-past tick active=").append(p.hasActive).append('\n')
            out.append(p.overlayDump("Hello world, this   is\nnew\tline").prependIndent("    ")).append('\n')
            p.tickFarFuture()
            out.append("after far-future tick active=").append(p.hasActive).append('\n')
            out.append(p.overlayDump("Hello world, this   is\nnew\tline").prependIndent("    ")).append('\n')
            step(p, "a", "Hello world, this   is\nnew\tline and more")
            step(p, "a", "Different start")
            step(p, "a", "Diff")
        }
        // Bursts beyond the in-flight word cap render opaque at once.
        A.fade().also { p ->
            val words = (1..150).joinToString(" ") { "w$it" }
            step(p, "b", words)
            step(p, "b", "$words " + (151..160).joinToString(" ") { "w$it" })
            step(p, "b", "$words " + (151..161).joinToString(" ") { "w$it" })
            step(p, "b", "$words " + (151..161).joinToString(" ") { "w$it" } + " next")
        }
        A.fade().also { p ->
            step(p, "c", (1..161).joinToString(" ") { "w$it" })
            step(p, "c", (1..161).joinToString(" ") { "w$it" } + " tail")
        }
        // An overlay over text shorter than a range skips that range.
        A.fade().also { p ->
            p.ingest("one two three")
            out.append("short base\n").append(p.overlayDump("one two").prependIndent("    ")).append('\n')
        }
        // Emoji and CJK words.
        A.fade().also { p ->
            step(p, "d", "中文")
            step(p, "d", "中文 内容👍🏽 ok")
        }
        MarkdownGoldens.check("fade", out.toString())
    }
}
