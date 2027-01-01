package com.usesenko.app.decks

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.usesenko.app.decks.office.SlideCanvas
import kotlin.math.abs

/** The canvas's zoom and pan (px), as its gestures left them: the canvas and the Document menu both move them. */
internal class SlideViewport(zoom: Float = 1f, panX: Float = 0f, panY: Float = 0f) {
    var zoom by mutableFloatStateOf(zoom)
    var panX by mutableFloatStateOf(panX)
    var panY by mutableFloatStateOf(panY)

    /** The whole slide, in the middle. */
    val isFitted: Boolean get() = abs(zoom - 1f) < 0.001f && panX == 0f && panY == 0f

    fun step(step: SlideCanvas.Zoom) {
        zoom = SlideCanvas.zoom(step, zoom.toDouble()).toFloat()
        if (step == SlideCanvas.Zoom.FIT) { panX = 0f; panY = 0f }
    }

    companion object {
        val Saver: Saver<SlideViewport, FloatArray> = Saver({ floatArrayOf(it.zoom, it.panX, it.panY) }, { SlideViewport(it[0], it[1], it[2]) })
    }
}

@Composable
internal fun rememberSlideViewport(): SlideViewport = rememberSaveable(saver = SlideViewport.Saver) { SlideViewport() }
