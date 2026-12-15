package com.usesenko.app.ui.util

import android.util.Patterns
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink

/**
 * A copper midway between paper and ink, so one constant holds on both themes. No colour reaches
 * 4.5:1 on both, which is why links also carry an underline.
 */
// style: exception (Markdown and code: links in tool output text, one copper for both themes, underlined; DefaultLinkColorTest pins its contrast)
internal val DefaultLinkColor = Color(0xFFC66030)

private val webSchemes = listOf("http://", "https://")

/** Turns the `http` and `https` URLs in [text] into links that call [onClick]. */
fun linkifyUrls(text: String, onClick: (String) -> Unit, linkColor: Color = DefaultLinkColor): AnnotatedString {
    if (text.isEmpty()) return AnnotatedString("")
    val style = TextLinkStyles(SpanStyle(color = linkColor, textDecoration = TextDecoration.Underline))
    val matcher = Patterns.WEB_URL.matcher(text)
    return buildAnnotatedString {
        var plainStart = 0
        while (matcher.find()) {
            val url = matcher.group()
            val scheme = url.lowercase()
            if (webSchemes.none(scheme::startsWith)) continue
            append(text, plainStart, matcher.start())
            withLink(LinkAnnotation.Url(url, style) { onClick(url) }) { append(url) }
            plainStart = matcher.end()
        }
        append(text, plainStart, text.length)
    }
}
