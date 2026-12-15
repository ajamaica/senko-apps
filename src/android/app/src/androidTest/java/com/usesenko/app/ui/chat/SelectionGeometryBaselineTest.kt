package com.usesenko.app.ui.chat

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.createFontFamilyResolver
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.MessageDigest

/**
 * SenkoTextKit selection geometry on real text layouts (hit-testing, handle anchors and grab areas, the
 * toolbar's anchor rects, the highlight pixels), dumped as text and compared with the dump recorded on
 * the pre-rewrite controller (`markdown-baselines/<configuration>/selection-geometry.txt` in the test
 * APK's assets; record with `markdownBaseline=record`, then adb pull from the app's external files).
 */
@RunWith(AndroidJUnit4::class)
class SelectionGeometryBaselineTest {

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val recording get() = InstrumentationRegistry.getArguments().getString("markdownBaseline") == "record"

    private val configuration: String get() {
        val model = android.os.Build.MODEL.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val dpi = context.resources.displayMetrics.densityDpi
        return "$model-${dpi}dpi-api${android.os.Build.VERSION.SDK_INT}"
    }

    private val measurer by lazy { TextMeasurer(createFontFamilyResolver(context), Density(context), LayoutDirection.Ltr) }

    private fun layout(text: String, widthPx: Int): TextLayoutResult =
        measurer.measure(AnnotatedString(text), TextStyle(fontSize = 16.sp), constraints = Constraints(maxWidth = widthPx))

    private class Placed(val id: TextShardId, val text: String, val layout: TextLayoutResult, val origin: Offset)

    private fun shard(p: Placed) = TextShard(
        id = p.id,
        plainText = p.text,
        textLayoutResult = p.layout,
        positionInWindow = { p.origin },
        sizePx = { p.layout.size },
    )

    private fun highlightHash(p: Placed, selection: TextSelection, controller: SelectionController?): String {
        val size = p.layout.size
        val bitmap = ImageBitmap(size.width.coerceAtLeast(1), size.height.coerceAtLeast(1))
        CanvasDrawScope().draw(Density(context), LayoutDirection.Ltr, Canvas(bitmap), Size(size.width.toFloat(), size.height.toFloat())) {
            drawSelectionForShard(p.id, p.layout, selection, controller, Color.Red)
        }
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.asAndroidBitmap().getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        val digest = MessageDigest.getInstance("SHA-256")
        pixels.forEach { digest.update(byteArrayOf((it shr 24).toByte(), (it shr 16).toByte(), (it shr 8).toByte(), it.toByte())) }
        return digest.digest().take(8).joinToString("") { "%02x".format(it) } + " red=" + pixels.count { it != 0 }
    }

    @Test
    fun selectionGeometryMatchesTheRecording() {
        val out = StringBuilder()
        instrumentation.runOnMainSync {
            val texts = listOf(
                "First paragraph with enough words to wrap onto more than one line in this width.",
                "Short.",
                "张三，项目经理。第二句话在这里，继续写一些中文内容让它换行。",
                "Third paragraph, last one: it also wraps when the width is narrow enough here.",
            )
            var y = 40f
            val placed = texts.mapIndexed { i, t ->
                val l = layout(t, 600)
                Placed(TextShardId("m", "mdblock:m:$i"), t, l, Offset(24f, y)).also { y += l.size.height + 30f }
            }
            val c = SelectionController()
            placed.forEach { c.register(shard(it)) }
            fun log(label: String, value: Any?) = out.append(label).append(" = ").append(value).append('\n')
            for (p in placed) log("size ${p.id.shardId}", "${p.layout.size} lines=${p.layout.lineCount}")
            // Hit-testing over a grid of window points.
            for (px in listOf(0f, 25f, 100f, 300f, 620f, 900f)) for (py in listOf(0f, 41f, 60f, 100f, 150f, 200f, 260f, 330f, 500f)) {
                val p = Offset(px, py)
                log("hit $px,$py", c.hitTest(p))
                log("strict $px,$py", c.hitTestStrict(p))
            }
            // Selections and everything derived from them.
            val selections = listOf(
                TextSelection(TextPosition(placed[0].id, 6), TextPosition(placed[0].id, 40)),
                TextSelection(TextPosition(placed[0].id, 70), TextPosition(placed[2].id, 9)),
                TextSelection(TextPosition(placed[3].id, 12), TextPosition(placed[1].id, 2)),
                TextSelection(TextPosition(placed[2].id, 0), TextPosition(placed[2].id, 999)),
                TextSelection(TextPosition(placed[1].id, 3), TextPosition(placed[1].id, 3)),
            )
            for ((n, s) in selections.withIndex()) {
                c.selection.value = s
                log("sel$n start", c.handleAnchor(SelectionController.Handle.Start))
                log("sel$n end", c.handleAnchor(SelectionController.Handle.End))
                log("sel$n centerX", c.handlesCenterX())
                log("sel$n startLine", c.draggedHandleLineRect(SelectionController.Handle.Start))
                log("sel$n endLine", c.draggedHandleLineRect(SelectionController.Handle.End))
                log("sel$n visibleEnd", c.visibleSelectionEndLineRect())
                log("sel$n visible", c.visibleSelectionWindowRect())
                log("sel$n text", c.selectedPlainText())
                for (g in listOf(Offset(30f, 80f), Offset(200f, 120f), Offset(400f, 300f))) log("sel$n grab $g", c.grabHandleAt(g, 147f))
                for (p in placed) {
                    log("sel$n paint ${p.id.shardId}", highlightHash(p, s, c))
                    log("sel$n paint-solo ${p.id.shardId}", highlightHash(p, s, null))
                }
            }
            // The end shard scrolled away: the toolbar falls back to the lowest visible line.
            c.selection.value = selections[1]
            c.unregister(placed[2].id)
            log("gone visibleEnd", c.visibleSelectionEndLineRect())
            log("gone visible", c.visibleSelectionWindowRect())
            log("gone end", c.handleAnchor(SelectionController.Handle.End))
            c.beginSelectionWord(TextPosition(placed[3].id, 20))
            log("word", c.selection.value)
            log("word start", c.handleAnchor(SelectionController.Handle.Start))
        }
        val dir = File(context.getExternalFilesDir(null), "markdown-baselines/$configuration").apply { mkdirs() }
        File(dir, if (recording) "selection-geometry.txt" else "after-selection-geometry.txt").writeText(out.toString())
        if (recording) return
        val expected = runCatching {
            instrumentation.context.assets.open("markdown-baselines/$configuration/selection-geometry.txt").bufferedReader().use { it.readText() }
        }.getOrNull()
        assumeTrue("no selection geometry baseline for $configuration", expected != null)
        assertEquals(expected, out.toString())
    }
}
