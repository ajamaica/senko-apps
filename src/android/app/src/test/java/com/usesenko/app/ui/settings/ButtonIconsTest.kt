package com.usesenko.app.ui.settings

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Selection controls (segmented buttons, chips), `Surface(onClick)` and clickable rows are not scanned: they are not
 * action buttons. Every button of the settings pages and the onboarding model page shows an icon before or beside its label (the
 * design rule: no text-only buttons). Reads the sources: a button whose content draws text and calls no icon is
 * text only, also when the text is behind an `if` or the content is a named `content =` argument.
 */
class ButtonIconsTest {
    private val roots = listOf("src/main/java/com/usesenko/app/ui/settings", "src/main/java/com/usesenko/app/ui/onboarding/ModelSelectionPage.kt")

    /** Named exceptions, each with its reason: `file:line` of a button that is text only on purpose. None today. */
    private val allowed = emptyMap<String, String>()

    private val call = Regex("""\b(TextButton|OutlinedButton|Button|FilledTonalButton|ElevatedButton|SenkoButton|SenkoOutlinedButton|SenkoTextButton)\(""")
    private val drawsAnIcon = Regex("""\b(Icon|EditorButtonLabel|SenkoIcon)\(""")

    private fun balanced(text: String, start: Int, open: Char, close: Char): Int {
        var depth = 1
        var index = start
        while (index < text.length && depth > 0) {
            when (text[index]) { open -> depth++; close -> depth-- }
            index++
        }
        return index
    }

    /** [source] with comments and the insides of string literals blanked (same length), so neither fools the scan. */
    private fun code(source: String): String {
        val out = StringBuilder(source)
        var i = 0
        while (i < source.length) {
            when {
                source.startsWith("//", i) -> { while (i < source.length && source[i] != '\n') { out[i] = ' '; i++ } }
                source.startsWith("/*", i) -> {
                    val end = source.indexOf("*/", i + 2).let { if (it < 0) source.length else it + 2 }
                    for (k in i until end) if (source[k] != '\n') out[k] = ' '
                    i = end
                }
                source[i] == '"' -> {
                    i++
                    while (i < source.length && source[i] != '"') { if (source[i] == '\\') { out[i] = ' '; i++ }; if (i < source.length) out[i] = ' '; i++ }
                    i++
                }
                else -> i++
            }
        }
        return out.toString()
    }

    /**
     * The parts of [content] drawn in each branch of an if/else at its own level (not one inside a call's arguments),
     * or [content] itself when it has none. A progress indicator counts as the busy branch's icon.
     */
    private fun branches(content: String): List<String> {
        val parts = mutableListOf<String>()
        var depth = 0
        var start = 0
        var i = 0
        while (i < content.length) {
            when (content[i]) { '(' -> depth++; ')' -> depth-- }
            if (depth == 0 && content.startsWith("else", i) && (i == 0 || !content[i - 1].isLetterOrDigit()) &&
                (i + 4 >= content.length || !content[i + 4].isLetterOrDigit())) {
                parts += content.substring(start, i); start = i + 4
            }
            i++
        }
        return parts + content.substring(start)
    }

    private fun textOnlyButtons(original: String): List<Int> {
        val source = code(original)
        return call.findAll(source).mapNotNull { match ->
            val argsEnd = balanced(source, match.range.last + 1, '(', ')')
            val arguments = source.substring(match.range.last + 1, argsEnd - 1)
            val rest = source.substring(argsEnd).trimStart()
            val content = when {
                rest.startsWith("{") -> rest.substring(1, balanced(rest, 1, '{', '}') - 1)
                Regex("""\bcontent\s*=""").containsMatchIn(arguments) -> arguments.substringAfter("content").substringAfter("=")
                else -> return@mapNotNull null
            }
            // Text only: a branch draws text without an icon, or the whole content draws neither (a helper or a
            // lambda value that is not an icon-and-label control).
            val textWithoutIcon = branches(content).any { "Text(" in it && !drawsAnIcon.containsMatchIn(it) && "ProgressIndicator(" !in it }
            val neither = "Text(" !in content && !drawsAnIcon.containsMatchIn(content) && !content.contains("ProgressIndicator(")
            if (textWithoutIcon || neither) source.substring(0, match.range.first).count { it == '\n' } + 1 else null
        }.toList()
    }

    @Test fun noSettingsButtonIsTextOnly() {
        val files = roots.map(::File).flatMap { if (it.isFile) listOf(it) else it.walk().filter { f -> f.extension == "kt" }.toList() }
        assertTrue(files.size > 30)
        val found = files.flatMap { file -> textOnlyButtons(file.readText()).map { "${file.name}:$it" } }.filterNot { it in allowed }
        assertEquals(emptyList<String>(), found)
    }

    @Test fun theScanFindsTextOnlyButtonsInEveryShape() {
        assertEquals(listOf(1), textOnlyButtons("TextButton(onClick = { go() }, modifier = Modifier) { Text(\"Go\") }"))
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}) {\n    if (busy) CircularProgressIndicator() else Text(\"Go\")\n}"))
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}, content = { Text(\"Go\") })"))
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}, content={ Text(\"Go\") })"))
        // A word that merely contains "Icon" is not an icon.
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}) { Text(\"Go\", modifier = Modifier.semantics { iconTint = 1 }) }"))
        // An icon in one branch only, or only in a comment or a string, does not count.
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}) { if (busy) Icon(Icons.Outlined.Sync, null) else Text(\"Go\") }"))
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}) { Text(\"Go\") /* Icon( later */ }"))
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}) { Text(\"Icon(\") }"))
        // Content drawn by a helper that is neither text nor an icon.
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = {}) { Label(text) }"))
        // A comment between the arguments and the content, and brackets inside a string, do not hide a button.
        assertEquals(listOf(1), textOnlyButtons("Button(onClick = { log(\")(\") }) /* go */ { Text(\"Go\") }"))
        assertEquals(emptyList<Int>(), textOnlyButtons("Button(onClick = {}) {\n    EditorButtonLabel(Icons.Outlined.Check, \"Go\")\n}"))
        assertEquals(emptyList<Int>(), textOnlyButtons("OutlinedButton(onClick = {}) { Text(\"Open\"); Icon(Icons.Outlined.OpenInNew, null) }"))
        assertEquals(emptyList<Int>(), textOnlyButtons("Button(onClick = {}) { if (busy) CircularProgressIndicator() else EditorButtonLabel(Icons.Outlined.Link, \"Go\") }"))
        // An else inside the label's own expression is not a branch of the button.
        assertEquals(emptyList<Int>(), textOnlyButtons("OutlinedButton(onClick = {}) { Text(if (a) b else c); Icon(Icons.Outlined.OpenInNew, null) }"))
    }
}
