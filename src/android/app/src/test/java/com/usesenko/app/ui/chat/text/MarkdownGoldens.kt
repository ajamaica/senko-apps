package com.usesenko.app.ui.chat.text

import androidx.compose.ui.text.AnnotatedString
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import java.io.File
import java.security.MessageDigest

/**
 * Golden files for the chat markdown characterisation tests.
 *
 * The goldens were recorded on the markdown renderer as it was before the slice B rewrite
 * (`src/test/resources/chat-markdown-goldens/`), so every comparison here asks "does the new code
 * produce what the old code produced". When a golden is missing the actual text is written to
 * `build/chat-markdown-goldens-actual/` and the test fails, which is how they were recorded.
 */
internal object MarkdownGoldens {
    private const val DIR = "chat-markdown-goldens"

    fun check(name: String, actual: String) {
        val stream = javaClass.classLoader?.getResourceAsStream("$DIR/$name.txt")
        if (stream == null) {
            val out = File("build/$DIR-actual/$name.txt")
            out.parentFile?.mkdirs()
            out.writeText(actual)
            fail("no golden $DIR/$name.txt; wrote the actual output to ${out.absolutePath}")
            return
        }
        val expected = stream.bufferedReader().use { it.readText() }
        if (expected != actual) {
            val out = File("build/$DIR-actual/$name.txt")
            out.parentFile?.mkdirs()
            out.writeText(actual)
        }
        assertEquals("golden $name (actual in build/$DIR-actual/$name.txt)", expected, actual)
    }

    fun sha(text: String): String =
        MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }.take(16)
}

/** A neutral description of one parsed block, built by the adapter so the dump never sees parser types. */
internal data class BlockNode(
    val kind: String,
    val raw: String,
    val fields: List<Pair<String, String>> = emptyList(),
    /** The texts the renderer runs through the inline parser for this block, in render order. */
    val inlineTexts: List<String> = emptyList(),
    val children: List<BlockNode> = emptyList(),
)

internal object MarkdownDump {

    fun quote(s: String): String = buildString {
        append('"')
        for (c in s) when {
            c == '\n' -> append("\\n")
            c == '\t' -> append("\\t")
            c == '"' -> append("\\\"")
            c == '\\' -> append("\\\\")
            c.code < 0x20 || c == ' ' -> append("\\u%04x".format(c.code))
            else -> append(c)
        }
        append('"')
    }

    fun annotated(a: AnnotatedString): String = buildString {
        append("text=").append(quote(a.text)).append('\n')
        for (s in a.spanStyles) {
            val st = s.item
            append("  span[").append(s.start).append(',').append(s.end).append(")")
            st.fontWeight?.let { append(" w=").append(it.weight) }
            st.fontStyle?.let { append(" style=").append(it) }
            st.textDecoration?.let { append(" deco=").append(it) }
            st.fontFamily?.let { append(" family=").append(it) }
            if (st.color != androidx.compose.ui.graphics.Color.Unspecified) append(" color=").append(st.color.value.toString(16))
            append('\n')
        }
        for (p in a.paragraphStyles) append("  para[").append(p.start).append(',').append(p.end).append(")\n")
        for (r in a.getStringAnnotations(0, a.length)) {
            append("  ann[").append(r.start).append(',').append(r.end).append(") ")
                .append(r.tag).append('=').append(quote(r.item)).append('\n')
        }
    }

    fun blocks(nodes: List<BlockNode>, indent: String = ""): String = buildString {
        for (n in nodes) {
            append(indent).append(n.kind).append(" raw=").append(quote(n.raw))
            for ((k, v) in n.fields) append(' ').append(k).append('=').append(quote(v))
            append('\n')
            for (t in n.inlineTexts) append(indent).append("  inline ").append(quote(t)).append('\n')
            if (n.children.isNotEmpty()) append(blocks(n.children, "$indent    "))
        }
    }

    /** Every inline text of [nodes] (recursively), in render order. */
    fun inlineTexts(nodes: List<BlockNode>): List<String> =
        nodes.flatMap { it.inlineTexts + inlineTexts(it.children) }
}
