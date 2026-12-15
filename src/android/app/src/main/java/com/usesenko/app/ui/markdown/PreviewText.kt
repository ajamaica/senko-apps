package com.usesenko.app.ui.markdown

import androidx.compose.ui.text.*
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import com.usesenko.app.ui.chat.text.InlineMarkdown
import com.usesenko.app.ui.chat.text.MarkdownColors

internal object PreviewText {
    data class Piece(val text: String, val formula: Boolean = false)
    private val token = Regex("\uFFFCMATH\\d+\uFFFC")

    fun pieces(text: String, formulas: Map<String, MarkdownParser.MathSpan>): List<Piece> = buildList {
        var consumed = 0
        for (match in token.findAll(text)) {
            if (match.range.first > consumed) add(Piece(text.substring(consumed, match.range.first)))
            formulas[match.value]?.let { add(Piece(it.latex, true)) }
            consumed = match.range.last + 1
        }
        if (consumed < text.length) add(Piece(text.substring(consumed)))
    }

    fun annotate(text: String, colors: MarkdownColors, fontSize: TextUnit, listener: LinkInteractionListener): AnnotatedString {
        val parsed = InlineMarkdown.parse(text, colors)
        return AnnotatedString.Builder(parsed).apply {
            parsed.getStringAnnotations(InlineMarkdown.URL_TAG, 0, parsed.length).forEach {
                addLink(LinkAnnotation.Url(it.item, linkInteractionListener = listener), it.start, it.end)
            }
            parsed.getStringAnnotations(InlineMarkdown.INLINE_CODE_TAG, 0, parsed.length).forEach {
                addStyle(SpanStyle(background = colors.inlineCodeBg,
                    // style: exception (Markdown and code: inline code a step smaller than the text around it)
                    fontSize = if (fontSize.isSp) (fontSize.value * .85f).sp else TextUnit.Unspecified), it.start, it.end)
            }
        }.toAnnotatedString()
    }
}
