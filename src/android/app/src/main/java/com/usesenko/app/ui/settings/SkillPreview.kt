package com.usesenko.app.ui.settings

/**
 * The markdown a skill's page previews from its [body]: the first [limit] lines that hold text, with a run of blank
 * lines between them kept as one blank line, so paragraphs stay apart and a heading after a paragraph is drawn as a
 * heading. When lines with text are left out, a code fence the cut left open is closed and a paragraph of `…`
 * follows. Empty when the body has no line with text.
 */
internal fun skillPreview(body: String, limit: Int = 5): String {
    val kept = mutableListOf<String>()
    var withText = 0
    var blankBefore = false
    var cut = false
    for (line in body.lines()) {
        if (line.isBlank()) {
            blankBefore = withText > 0
            continue
        }
        if (withText == limit) {
            cut = true
            break
        }
        if (blankBefore) kept += ""
        blankBefore = false
        kept += line
        withText++
    }
    if (!cut) return kept.joinToString("\n")
    if (kept.count { it.trimStart().startsWith("```") } % 2 == 1) kept += "```"
    return kept.joinToString("\n") + "\n\n…"
}
