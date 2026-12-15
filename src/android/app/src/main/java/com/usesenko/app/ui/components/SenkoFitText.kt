package com.usesenko.app.ui.components

import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle

/**
 * Senko Style 1.0 fit text: one line in [style] that shrinks, in steps, to fit the width it is given rather than cut or
 * lose a character, never under [SenkoFitTextDefaults.Floor] (9 sp). For a value whose every character counts in the narrowest
 * bar (Videos' playhead timecode beside the transport). Prose never uses it: prose wraps.
 */
@Composable
fun SenkoFitText(text: String, style: TextStyle, color: Color, modifier: Modifier = Modifier, onTextLayout: ((TextLayoutResult) -> Unit)? = null) {
    BasicText(text, modifier, style = style.copy(color = color), maxLines = 1, softWrap = false, onTextLayout = onTextLayout,
        autoSize = TextAutoSize.StepBased(minFontSize = SenkoFitTextDefaults.Floor, maxFontSize = style.fontSize))
}

object SenkoFitTextDefaults {
    /** The smallest size fit text shrinks to: the type tokens' fit floor ([SenkoType.fitFloor], 9 sp). */
    val Floor = SenkoType.fitFloor
}
