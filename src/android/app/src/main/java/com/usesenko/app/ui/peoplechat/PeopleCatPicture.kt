package com.usesenko.app.ui.peoplechat

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import com.usesenko.app.peoplechat.PeopleCat
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoSpace

/** How large a person's picture is drawn. */
internal object PeopleCatSize {
    /** Beside a message. */
    val message: Dp = SenkoIconSize.display
    /** A row in a list of people. */
    val row: Dp = SenkoControl.hitArea - SenkoSpace.s4
    /** One of the cats standing for "a group" over a sheet's words. */
    val group: Dp = SenkoIconSize.hero + SenkoSpace.s16
    /** The person's own picture on the join and profile screens. */
    val hero: Dp = SenkoIconSize.hero * 2
}

/** The fur and the face drawn on it (eyes, nose, mouth). */
internal class PeopleCatFur(val coat: Color, val face: Color) {
    companion object {
        // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
        val dark = Color(0xFF332E26)

        fun of(name: String): PeopleCatFur = when (name) {
            // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
            "cream" -> PeopleCatFur(Color(0xFFF2DEB5), dark)
            // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
            "grey" -> PeopleCatFur(Color(0xFF9E9C96), dark)
            // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
            "ginger" -> PeopleCatFur(Color(0xFFDB8C45), dark)
            // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
            "black" -> PeopleCatFur(dark, Color(0xFFF7F2E8))
            // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
            else -> PeopleCatFur(Color(0xFFFFFCF5), dark)
        }
    }
}

/**
 * A person's picture in a group chat: a cat's face on a tinted circle. The server names the tint and the fur
 * ("sage-ginger"); the app draws it, so no image is ever uploaded. Decorative: the name beside it is what is read.
 */
@Composable
internal fun PeopleCatPicture(cat: String, size: Dp, modifier: Modifier = Modifier, online: Boolean = false) {
    val (tintName, furName) = PeopleCat.parts(cat)
    val palette = LocalSenkoPalette.current
    val tint = when (tintName) {
        "lilac" -> palette.lilac
        "peach" -> palette.peach
        "sand" -> palette.sand
        else -> palette.sage
    }
    val fur = PeopleCatFur.of(furName)
    val ring = MaterialTheme.colorScheme.background
    Canvas(modifier.size(size)) {
        val side = this.size.minDimension
        fun point(x: Float, y: Float) = Offset(x * side, y * side)
        drawCircle(tint, side / 2, Offset(side / 2, side / 2))
        // A black cat is outlined in its face colour, so it still reads on a dark tint.
        val outline = if (furName == "black") fur.face.copy(alpha = SenkoOpacity.disabled) else PeopleCatFur.dark.copy(alpha = SenkoOpacity.toneFill)
        val line = (side * 0.012f).coerceAtLeast(1f)
        // The ears first, then the head over where they join it.
        for (mirror in listOf(false, true)) {
            fun x(value: Float) = if (mirror) 1 - value else value
            val ear = Path().apply {
                moveTo(x(0.23f) * side, 0.52f * side)
                lineTo(x(0.25f) * side, 0.2f * side)
                lineTo(x(0.5f) * side, 0.4f * side)
                close()
            }
            drawPath(ear, fur.coat)
            drawPath(ear, outline, style = Stroke(line, join = StrokeJoin.Round))
        }
        val headAt = point(0.2f, 0.34f)
        val headSize = Size(0.6f * side, 0.5f * side)
        drawOval(fur.coat, headAt, headSize)
        drawOval(outline, headAt, headSize, style = Stroke(line))
        // The head's outline stops where the ears begin.
        drawPath(Path().apply {
            moveTo(0.27f * side, 0.46f * side)
            lineTo(0.3f * side, 0.36f * side)
            lineTo(0.7f * side, 0.36f * side)
            lineTo(0.73f * side, 0.46f * side)
            close()
        }, fur.coat)
        for (eye in listOf(0.38f, 0.62f)) drawOval(fur.face, point(eye - 0.03f, 0.535f), Size(0.06f * side, 0.075f * side))
        drawPath(Path().apply {
            moveTo(0.47f * side, 0.655f * side)
            lineTo(0.53f * side, 0.655f * side)
            lineTo(0.5f * side, 0.69f * side)
            close()
        }, fur.face)
        drawPath(Path().apply {
            moveTo(0.44f * side, 0.735f * side)
            quadraticTo(0.49f * side, 0.75f * side, 0.5f * side, 0.69f * side)
            quadraticTo(0.51f * side, 0.75f * side, 0.56f * side, 0.735f * side)
        }, fur.face, style = Stroke((side * 0.022f).coerceAtLeast(1.5f), cap = StrokeCap.Round))
        // The dot that says this person has the app open, on the picture's lower corner.
        if (online) {
            val dot = (side * 0.15f).coerceAtLeast(SenkoSpace.s4.toPx())
            val centre = Offset(side - dot, side - dot)
            drawCircle(ring, dot + SenkoSpace.s2.toPx(), centre)
            drawCircle(palette.success, dot, centre)
        }
    }
}
