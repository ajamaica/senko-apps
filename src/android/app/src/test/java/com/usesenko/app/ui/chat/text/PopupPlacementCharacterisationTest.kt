package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.text.MarkdownCharacterisationAdapter as A
import org.junit.Test

/**
 * Where the selection toolbars, the overflow menu and the handle hit boxes are placed, over a grid of
 * anchors, viewports and popup sizes, recorded on the pre-rewrite position providers. Also the KaTeX
 * request encoding (cache key and JS call).
 */
class PopupPlacementCharacterisationTest {

    private val window = IntSize(1080, 2200)
    private val popups = listOf(IntSize(600, 120), IntSize(1200, 120), IntSize(300, 2400), IntSize(0, 0))
    private val ys = listOf(-50, 0, 10, 100, 170, 1000, 2100, 2190, 2300)
    private val xs = listOf(-40, 0, 5, 540, 1000, 1075, 1200)

    @Test
    fun `popups land where they used to`() {
        val out = StringBuilder()
        val viewports = listOf<Rect?>(null, Rect(0f, 200f, 1080f, 1900f), Rect(40f, 300f, 1000f, 700f))
        for (popup in popups) for (x in xs) for (y in ys) {
            val anchor = IntRect(x, y, x + 120, y + 48)
            out.append("text-toolbar p=$popup a=$anchor -> ").append(A.placeTextToolbar(anchor, window, popup)).append('\n')
            out.append("overflow p=$popup a=($x,$y) -> ").append(A.placeOverflow(Offset(x.toFloat(), y.toFloat()), window, popup)).append('\n')
            for (start in listOf(true, false)) {
                out.append("handle start=$start p=$popup a=($x,$y) -> ")
                    .append(A.placeHandle(Offset(x + 0.6f, y + 0.4f), start, 147f, window, popup)).append('\n')
            }
            for (vp in viewports) for (cursor in listOf(false, true)) for (center in listOf<Float?>(null, x + 33.7f)) {
                out.append("selection p=$popup a=$anchor vp=$vp cursor=$cursor cx=$center -> ")
                    .append(A.placeSelectionToolbar(anchor, vp, center, cursor, window, popup)).append('\n')
            }
        }
        // The (0,0,0,0) "selection is off-screen" sentinel, and a cursor at the origin.
        for (vp in viewports) for (cursor in listOf(false, true)) for (popup in popups) {
            out.append("sentinel p=$popup vp=$vp cursor=$cursor -> ")
                .append(A.placeSelectionToolbar(IntRect(0, 0, 0, 0), vp, null, cursor, window, popup)).append('\n')
        }
        MarkdownGoldens.check("popup-placement", out.toString())
    }

    @Test
    fun `katex requests are encoded as before`() {
        val out = StringBuilder()
        val samples = listOf("x", "\\frac{a}{b}", "it's", "a\nb\r\nc", "back\\slash'quote", "", "中文 \\text{é}")
        for (latex in samples) for (display in listOf(false, true)) for (dark in listOf(false, true)) {
            out.append(MarkdownDump.quote(A.katexKey(latex, display, dark, 17))).append(" | ")
                .append(MarkdownDump.quote(A.katexJs(latex, display, 17, dark))).append('\n')
        }
        MarkdownGoldens.check("katex-requests", out.toString())
    }
}
