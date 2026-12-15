package com.usesenko.app.ui.chat

import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit

/**
 * The message views' text in one call: a Text whose sizes are design sizes in
 * sp that follow the in-app text size ([scaledSp]). Every argument left at its
 * default is the Text default, so a Label draws exactly what the equivalent
 * Text call does.
 *
 * @param size font size (scaled); @param lineHeight line height (scaled), none by default.
 * @param mono monospaced family; @param ellipsis cut overflow with "…" instead of clipping.
 */
@Composable
internal fun Label(
    text: String,
    size: Float,
    color: Color,
    modifier: Modifier = Modifier,
    weight: FontWeight? = null,
    mono: Boolean = false,
    lineHeight: Float? = null,
    maxLines: Int = Int.MAX_VALUE,
    ellipsis: Boolean = false,
    softWrap: Boolean = true,
) {
    // The String overload on purpose: Text(String) and Text(AnnotatedString) take different text nodes.
    Text(
        text = text,
        modifier = modifier,
        color = color,
        fontSize = scaledSp(size),
        fontWeight = weight,
        fontFamily = if (mono) FontFamily.Monospace else null,
        lineHeight = lineHeight?.let { scaledSp(it) } ?: TextUnit.Unspecified,
        overflow = if (ellipsis) TextOverflow.Ellipsis else TextOverflow.Clip,
        softWrap = softWrap,
        maxLines = maxLines,
    )
}

@Composable
internal fun Label(
    text: AnnotatedString,
    size: Float,
    color: Color,
    modifier: Modifier = Modifier,
    weight: FontWeight? = null,
    mono: Boolean = false,
    lineHeight: Float? = null,
    maxLines: Int = Int.MAX_VALUE,
    ellipsis: Boolean = false,
    softWrap: Boolean = true,
    style: TextStyle = LocalTextStyle.current,
) {
    Text(
        text = text,
        modifier = modifier,
        style = style,
        color = color,
        fontSize = scaledSp(size),
        fontWeight = weight,
        fontFamily = if (mono) FontFamily.Monospace else null,
        lineHeight = lineHeight?.let { scaledSp(it) } ?: TextUnit.Unspecified,
        overflow = if (ellipsis) TextOverflow.Ellipsis else TextOverflow.Clip,
        softWrap = softWrap,
        maxLines = maxLines,
    )
}
