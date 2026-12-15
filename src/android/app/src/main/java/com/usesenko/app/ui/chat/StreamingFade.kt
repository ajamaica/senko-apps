package com.usesenko.app.ui.chat

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.chat.text.FadeTimeline
import kotlinx.coroutines.flow.first

/** True only around the block a live reply is still growing: its new words fade in. */
internal val LocalAppendOnlyFade = compositionLocalOf { false }

/**
 * Whether new words fade in. Reduced motion shows them at full colour at once; with no controller there
 * is no overlay, so turning it on mid-fade also leaves nothing partly transparent.
 */
internal fun fadesNewWords(appendOnly: Boolean, reduceMotion: Boolean): Boolean = appendOnly && !reduceMotion

/** True where block renderers should use the incremental span parse. */
internal val LocalLiveIncremental = compositionLocalOf { false }

/**
 * Compose side of a [FadeTimeline]. The timeline keeps its words and alphas in snapshot collections, so
 * whatever reads [forEachFading] follows every fade frame. The text reads it while drawing
 * ([fadeNewWords]): a frame repaints the paragraph, and nothing is composed or laid out again.
 */
internal class FadeController(clockNanos: () -> Long = System::nanoTime) {
    private val timeline = FadeTimeline(mutableStateListOf(), mutableStateMapOf(), clockNanos)

    val hasActiveRanges: Boolean get() = timeline.active.isNotEmpty()

    fun ingest(newPlainText: String) = timeline.ingest(newPlainText)

    fun tick(nowNanos: Long): Boolean = timeline.advance(nowNanos)

    /**
     * Every fading word that lies inside a text of [textLength] characters, in text order, with its
     * opacity. The text on screen can trail [ingest], so words beyond its end are left out.
     */
    fun forEachFading(textLength: Int, action: (start: Int, end: Int, alpha: Float) -> Unit) {
        for (word in timeline.active) {
            if (word.end > textLength) continue
            action(word.start, word.end, timeline.alphaOf(word))
        }
    }
}

/**
 * How much of a word's ink to take away at [alpha]: all of it before the fade starts, none at the end.
 * Anything that is not a number shows the word, so text is never left hidden.
 */
internal fun fadeErasure(alpha: Float): Float = if (alpha.isNaN()) 0f else 1f - alpha.coerceIn(0f, 1f)

/**
 * Fades the new words of a laid-out text without touching the text: the glyphs are drawn into a layer
 * and each fading word's area (its selection path, so wrapped and right-to-left words are covered) is
 * thinned out to the word's opacity. Only the text's own ink is in the layer; whatever is drawn behind
 * it (selection, inline code backgrounds, the bubble) stays as it is. Put this last in the chain.
 *
 * [layout] is read while drawing and must be the result of the text that is drawn.
 */
internal fun Modifier.fadeNewWords(controller: FadeController, layout: () -> TextLayoutResult?): Modifier = composed {
    val paths = remember { FadePaths() }
    val erase = remember { Paint().apply { blendMode = BlendMode.DstOut } }
    val keep = remember { Paint() }
    drawWithContent {
        val result = layout()
        if (result == null || !controller.hasActiveRanges) {
            paths.clear()
            drawContent()
            return@drawWithContent
        }
        paths.keepFor(result)
        val lastVisible = if (result.lineCount == 0) 0 else result.getLineEnd(result.lineCount - 1)
        val length = minOf(result.layoutInput.text.length, lastVisible)
        // Wider than the text: a glyph may reach past its line box, and a layer clips to its bounds.
        val margin = FADE_LAYER_MARGIN.toPx()
        val canvas = drawContext.canvas
        canvas.saveLayer(Rect(-margin, -margin, size.width + margin, size.height + margin), keep)
        try {
            drawContent()
            controller.forEachFading(length) { start, end, alpha ->
                val erasure = fadeErasure(alpha)
                if (erasure <= 0f) return@forEachFading
                erase.alpha = erasure
                canvas.drawPath(paths.of(result, start, end), erase)
            }
        } finally {
            canvas.restore()
        }
    }
}

private val FADE_LAYER_MARGIN = 24.dp

/** The area of each fading word in one layout; a word keeps its place until the text is laid out again. */
private class FadePaths {
    private var result: TextLayoutResult? = null
    private val byRange = HashMap<Long, Path>()

    fun keepFor(layout: TextLayoutResult) {
        if (result !== layout) {
            byRange.clear()
            result = layout
        }
    }

    fun of(layout: TextLayoutResult, start: Int, end: Int): Path =
        byRange.getOrPut(start.toLong() shl 32 or end.toLong()) { layout.getPathForRange(start, end) }

    fun clear() {
        byRange.clear()
        result = null
    }
}

/**
 * Asks for frames only while words fade, for as long as the caller stays active. Each round rechecks
 * the flag, so words that land in the very frame the last fade ended start a new round.
 */
internal suspend fun FadeController.driveFadeFrames(): Nothing {
    while (true) {
        snapshotFlow { hasActiveRanges }.first { it }
        while (withFrameNanos { tick(it) }) continue
    }
}

@Composable
internal fun rememberFadeController(): FadeController = remember { FadeController() }

@Composable
internal fun FadeFrameDriver(controller: FadeController) {
    LaunchedEffect(controller) { controller.driveFadeFrames() }
}
