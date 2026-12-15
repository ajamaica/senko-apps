package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.SelectionController
import com.usesenko.app.ui.chat.TextPosition
import com.usesenko.app.ui.chat.TextSelection
import com.usesenko.app.ui.chat.TextShardId
import com.usesenko.app.ui.chat.isShardBetween
import com.usesenko.app.ui.chat.text.MarkdownCharacterisationAdapter as A
import org.junit.Test

/**
 * The parts of SenkoTextKit selection that need no text layout: word/sentence expansion, endpoint
 * ordering, containment, the copied text (single shard, across shards, across a code block) and the
 * per-message caches. Recorded on the pre-rewrite controller. Geometry (hit-testing, handles, the
 * highlight) needs real layouts and is covered by the instrumented SelectionGeometryBaselineTest.
 */
class SelectionCharacterisationTest {

    private val out = StringBuilder()

    private fun log(label: String, value: Any?) {
        out.append(label).append(" = ").append(
            when (value) {
                is String -> MarkdownDump.quote(value)
                is TextSelection -> "${value.start.shard.shardId}@${value.start.charOffset}..${value.end.shard.shardId}@${value.end.charOffset}"
                is Pair<*, *> -> {
                    val a = value.first as TextPosition
                    val b = value.second as TextPosition
                    "${a.shard.shardId}@${a.charOffset} -> ${b.shard.shardId}@${b.charOffset}"
                }
                else -> value.toString()
            },
        ).append('\n')
    }

    private fun id(msg: String, shard: String) = TextShardId(msg, shard)

    private fun SelectionController.add(id: TextShardId, text: String, y: Float, atomic: Boolean = false) =
        register(A.shard(id, text, Offset(10f, y), IntSize(300, 40), atomic))

    private val prose = listOf(
        "Hello world. Second sentence here!",
        "  leading spaces, then words",
        "张三，项目经理。这是第二句",
        "no punctuation at all",
        "ends with stop.",
        "a\nb\nc",
        "   ",
        "x",
        "Price: 1,200.50 dollars; ok? yes!",
        "مرحبا بالعالم، كيف الحال؟",
    )

    @Test
    fun `layout-free selection behaviour matches the recording`() {
        // 1. Word / sentence expansion at every offset of every sample.
        for ((i, text) in prose.withIndex()) {
            for (offset in -1..text.length + 1) {
                val c = SelectionController()
                val sid = id("m", "mdblock:m:$i")
                c.add(sid, text, 0f)
                c.beginSelectionWord(TextPosition(sid, offset))
                log("word[$i]@$offset", c.selection.value)
            }
        }
        // Atomic cells and the edge cases around them.
        for (cell in listOf("1,200", "  spaced value  ", "   ", "", "v1.2, beta")) {
            val c = SelectionController()
            val sid = id("m", "cell")
            c.add(sid, cell, 0f, atomic = true)
            c.beginSelectionWord(TextPosition(sid, 1))
            log("atomic[${MarkdownDump.quote(cell)}]", c.selection.value)
        }
        // Unregistered shard: collapsed caret.
        SelectionController().also { c ->
            c.beginSelectionWord(TextPosition(id("m", "ghost"), 3))
            log("unregistered", c.selection.value)
            c.replaceStart(TextPosition(id("m", "ghost"), 1))
            c.replaceEnd(TextPosition(id("m", "ghost"), 1))
            log("after replace", c.selection.value)
        }
        SelectionController().also { c ->
            c.replaceEnd(TextPosition(id("m", "a"), 1))
            log("replace without selection", c.selection.value)
        }

        // 2. A three-paragraph message, shards with document-order keys.
        val p0 = id("m1", "mdblock:m1:0")
        val p1 = id("m1", "mdblock:m1:1")
        val p2 = id("m1", "mdblock:m1:2")
        fun threeParagraphs() = SelectionController().apply {
            add(p2, "Third paragraph text.", 200f)
            add(p0, "First paragraph text.", 0f)
            add(p1, "Second one.", 100f)
        }
        threeParagraphs().also { c ->
            c.selection.value = TextSelection(TextPosition(p0, 6), TextPosition(p2, 5))
            log("cross forward", c.selectedPlainText())
            log("cross ordered", c.orderedEndpoints(c.selection.value!!))
            c.selection.value = TextSelection(TextPosition(p2, 5), TextPosition(p0, 6))
            log("cross backward", c.selectedPlainText())
            log("cross backward ordered", c.orderedEndpoints(c.selection.value!!))
            for (pos in listOf(TextPosition(p0, 5), TextPosition(p0, 6), TextPosition(p1, 0), TextPosition(p2, 5), TextPosition(p2, 6))) {
                log("contains ${pos.shard.shardId}@${pos.charOffset}", c.selectionContains(pos))
            }
            log("between p0 p2 p1", c.isShardBetween(p0, p2, p1))
            log("between p0 p1 p2", c.isShardBetween(p0, p1, p2))
            log("single message", c.singleMessageId())
            c.selection.value = TextSelection(TextPosition(p1, 9), TextPosition(p1, 2))
            log("single shard backward", c.selectedPlainText())
            c.selection.value = TextSelection(TextPosition(p1, -4), TextPosition(p1, 99))
            log("single shard clamped", c.selectedPlainText())
        }
        // Ids as MdText really registers them ("<base>#<n>"): the order key does not parse, so
        // ordering falls back to window y.
        threeParagraphs().also { c ->
            val a = id("m1", "text:b1#0")
            val b = id("m1", "text:b1#1")
            c.add(a, "Upper text node.", 300f)
            c.add(b, "Lower text node.", 400f)
            c.selection.value = TextSelection(TextPosition(b, 5), TextPosition(a, 6))
            log("suffixed ordered", c.orderedEndpoints(c.selection.value!!))
            log("suffixed text", c.selectedPlainText())
            log("suffixed between", c.isShardBetween(a, b, p2))
        }
        // Middle shard unregistered (scrolled away): the document registry fills it in.
        threeParagraphs().also { c ->
            c.unregister(p1)
            c.selection.value = TextSelection(TextPosition(p0, 0), TextPosition(p2, 5))
            log("gap without registry", c.selectedPlainText())
            log("gap with registry", c.selectedPlainText(mapOf(p1 to "Second one.")))
            log("contains unregistered middle", c.selectionContains(TextPosition(p1, 3)))
        }
        // An endpoint shard gone and no order key: ordering is impossible.
        SelectionController().also { c ->
            val x = id("m2", "legacy")
            val y = id("m2", "other")
            c.add(x, "Legacy whole message.", 0f)
            c.selection.value = TextSelection(TextPosition(x, 7), TextPosition(y, 3))
            log("unordered endpoints", c.orderedEndpoints(c.selection.value!!))
            log("unordered text", c.selectedPlainText())
            log("unordered contains", c.selectionContains(TextPosition(x, 8)))
            c.unregister(x)
            log("unordered text, start gone", c.selectedPlainText())
        }

        // 3. A selection across a code block, recovered from the message markdown.
        val md = "Intro line here.\n\n```kotlin\nval x = 1\n```\n\nOutro line here."
        SelectionController().also { c ->
            val a = id("m3", "mdblock:m3:0")
            val b = id("m3", "mdblock:m3:2")
            c.add(a, "Intro line here.", 0f)
            c.add(b, "Outro line here.", 120f)
            c.selection.value = TextSelection(TextPosition(a, 6), TextPosition(b, 5))
            log("no markdown cached", c.selectedPlainText())
            c.rememberMessageMarkdown("m3", md)
            log("with markdown cached", c.selectedPlainText())
            log("message markdown", c.selectionMessageMarkdown())
            c.rememberMessageMarkdown("m3", "")
            log("empty markdown ignored", c.selectionMessageMarkdown())
            c.rememberMessageMarkdown("m3", "Intro line here.\n\nOutro line here.")
            log("prose-only slice keeps the walk", c.selectedPlainText())
            c.rememberMessageMarkdown("m3", "Intro line here.\n| a | b |\n|---|---|\nOutro line here.")
            log("table slice", c.selectedPlainText())
            c.rememberMessageMarkdown("m3", "Intro line here. §§x§§ Outro line here.".replace('§', '$'))
            log("display math slice", c.selectedPlainText())
            c.clearSelection()
            log("cleared selection", c.selection.value)
            log("cleared markdown", c.selectionMessageMarkdown())
        }
        // Long anchors are cut to 24 chars.
        SelectionController().also { c ->
            val a = id("m4", "mdblock:m4:0")
            val b = id("m4", "mdblock:m4:3")
            val head = "This opening paragraph is definitely longer than twenty four characters."
            val tail = "And the closing paragraph is also much longer than the anchor cap."
            c.add(a, head, 0f)
            c.add(b, tail, 300f)
            c.rememberMessageMarkdown("m4", "$head\n\n~~~\ncode\n~~~\n\n$tail")
            c.selection.value = TextSelection(TextPosition(a, 3), TextPosition(b, tail.length - 2))
            log("long anchors", c.selectedPlainText())
        }
        // 4. Two messages.
        SelectionController().also { c ->
            val a = id("mA", "mdblock:mA:0")
            val b = id("mB", "mdblock:mB:0")
            c.add(a, "Message A text.", 0f)
            c.add(b, "Message B text.", 100f)
            c.rememberMessageMarkdown("mA", "Message A text.")
            c.selection.value = TextSelection(TextPosition(b, 4), TextPosition(a, 8))
            log("cross message text", c.selectedPlainText())
            log("cross message id", c.singleMessageId())
            log("cross message markdown", c.selectionMessageMarkdown())
            log("cross message between", c.isShardBetween(a, b, a))
        }
        // 5. Table actions and the context-menu request lifetime.
        SelectionController().also { c ->
            val a = id("mT", "cell")
            c.add(a, "cell", 0f)
            var copied = 0
            c.rememberTableActions("mT", SelectionController.TableActions({ copied++ }, { copied += 10 }))
            log("table actions without selection", c.selectionTableActions() != null)
            c.selection.value = TextSelection(TextPosition(a, 0), TextPosition(a, 4))
            c.selectionTableActions()?.copyTableMarkdown?.invoke()
            c.selectionTableActions()?.copyTableImage?.invoke()
            log("table actions fired", copied)
            c.forgetTableActions("mT")
            log("table actions after forget", c.selectionTableActions() != null)
            c.requestContextMenu(Offset(3f, 4f))
            log("menu", c.contextMenuRequest.value)
            c.dismissContextMenu()
            log("menu dismissed", c.contextMenuRequest.value)
            c.requestContextMenu(Offset(5f, 6f))
            c.clearSelection()
            log("menu after clear", c.contextMenuRequest.value)
            log("handles without selection", c.handleAnchor(SelectionController.Handle.Start))
            log("center without selection", c.handlesCenterX())
            log("window rect without selection", c.visibleSelectionWindowRect())
        }

        MarkdownGoldens.check("selection-layout-free", out.toString())
    }
}
