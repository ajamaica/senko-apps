package com.usesenko.app.decks

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Every `R.string` the Slides code (everything under `decks/`) uses exists in the default resources and in all 16 locales, so no
 * Slides word falls back to English. Lint can't see this for keys marked `tools:ignore="MissingTranslation"` (the
 * Sheets words Slides used to borrow; final review I4).
 */
class SlidesStringsTest {
    private val locales = listOf("ar", "de", "es", "fil", "fr", "in", "it", "ja", "ko", "ms", "nl", "pl", "pt-rBR", "ro", "ru", "th", "tr", "uk", "vi", "zh", "zh-rTW")

    /** The app module's `src/main`, found from the working directory (the module, or anywhere above it). */
    private val main: File by lazy {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            for (candidate in listOf(File(dir, "src/main"), File(dir, "app/src/main"), File(dir, "src/android/app/src/main"))) {
                if (File(candidate, "java/com/usesenko/app/decks").isDirectory) return@lazy candidate
            }
            dir = dir.parentFile
        }
        throw AssertionError("app/src/main not found above ${File("").absolutePath}")
    }

    private val name = Regex("""<(?:string|plurals) name="(\w+)"""")

    private fun names(folder: String): Set<String> =
        File(main, "res/$folder").listFiles { file -> file.extension == "xml" }.orEmpty()
            .flatMap { file -> name.findAll(file.readText()).map { it.groupValues[1] }.toList() }.toSet()

    /**
     * The Slides code's `R.string` names. The framework's `android.R.string.*` (already localized by Android; Meta+/'s Select
     * All, ruling 24) is not ours; the app's own `R.string`, bare or fully qualified, is.
     */
    internal fun scan(source: String): Set<String> =
        Regex("""(?<!android\.)\bR\.string\.(\w+)""").findAll(source).map { it.groupValues[1] }.toSet()

    @Test fun theScanSkipsTheFrameworksStrings() {
        assertEquals(setOf("deck_format", "deck_canvas_pen"),
            scan("R.string.deck_format; android.R.string.selectAll; com.usesenko.app.R.string.deck_canvas_pen"))
    }

    @Test fun everySlidesStringIsInAll16Locales() {
        val used = File(main, "java/com/usesenko/app/decks").walkTopDown().filter { it.extension == "kt" }
            .flatMap { file -> scan(file.readText()) }.toSortedSet()
        assertTrue("the scan found the Slides strings", used.size > 100)
        val base = names("values")
        assertTrue("missing from values: ${used - base}", base.containsAll(used))
        val missing = locales.associateWith { used - names("values-$it") }.filterValues { it.isNotEmpty() }
        assertTrue("strings missing per locale: $missing", missing.isEmpty())
    }

    @Test fun slidesNoLongerBorrowsTheSheetsWords() {
        val borrowed = File(main, "java/com/usesenko/app/decks").walkTopDown().filter { it.extension == "kt" }
            .filter { Regex("""R\.string\.sheets_""").containsMatchIn(it.readText()) }.map { it.name }.toList()
        assertTrue("Sheets strings used by Slides: $borrowed", borrowed.isEmpty())
    }

    /** The string literals on one line as (start, end, text), nested ones in `${…}` too; each template is a space in the text. */
    private class Literals(private val line: String) {
        val found = mutableListOf<Triple<Int, Int, String>>()
        private val name = Regex("\\$[A-Za-z_]\\w*")
        private val char = Regex("'(?:\\\\.|[^\\\\'])*'")

        fun all(): List<Triple<Int, Int, String>> { code(0, false); return found.sortedBy { it.first } }

        private fun string(from: Int): Int {
            val text = StringBuilder()
            var i = from + 1
            while (i < line.length) {
                val c = line[i]
                val next = line.getOrNull(i + 1)
                when {
                    c == '\\' -> { text.append(line, i, minOf(i + 2, line.length)); i += 2 }
                    c == '"' -> { found += Triple(from, i + 1, text.toString()); return i + 1 }
                    c == '$' && next == '{' -> { i = code(i + 2, true); text.append(' ') }
                    c == '$' && next != null && (next in 'A'..'Z' || next in 'a'..'z' || next == '_') -> { i += name.find(line, i)!!.value.length; text.append(' ') }
                    else -> { text.append(c); i++ }
                }
            }
            found += Triple(from, line.length, text.toString())
            return i
        }

        private fun code(from: Int, braced: Boolean): Int {
            var depth = 0
            var i = from
            while (i < line.length) {
                val c = line[i]
                when {
                    line.startsWith("\"\"\"", i) -> { val end = line.indexOf("\"\"\"", i + 3); i = if (end < 0) line.length else end + 3 }
                    c == '"' -> i = string(i)
                    c == '\'' -> i += char.find(line, i)?.takeIf { it.range.first == i }?.value?.length ?: 1
                    line.startsWith("//", i) -> return line.length
                    braced && c == '{' -> { depth++; i++ }
                    braced && c == '}' -> { if (depth == 0) return i + 1; depth--; i++ }
                    else -> i++
                }
            }
            return i
        }
    }

    /**
     * English that the Kotlin code shows straight from a literal (slides_strings.py `kotlin_strays`): a literal a Text, label,
     * description or Deck field shows (`$` templates included), a failure message (`require`/`check` blocks, `error`,
     * `IllegalArgumentException`, `IllegalStateException`) unless [failures] is false (the engine boundary's files), a
     * capitalised word on an if/else, elvis or ifEmpty branch (not a `when` subject), and a list of words (not an
     * `x in listOf(…)` membership test, though a `for (x in listOf(…))` loop counts).
     */
    internal fun strays(source: String, failures: Boolean = true): List<String> {
        val shown = Regex("(?:Text\\(|contentDescription ?= ?|Image\\([\\w.]+, ?|label ?= ?|title ?= ?|DeckNumber\\(|DeckChoice\\(|DeckSwitch\\(|DeckInput\\()\$")
        val failure = Regex("(?:\\b(?:require|check)(?:NotNull)? ?\\(.*\\) ?\\{ ?|(?<![.\\w])error\\(|\\bIllegal(?:Argument|State)Exception\\()\$")
        val branch = Regex("(?:\\bif ?\\(.*\\) ?|\\belse ?|\\?: ?|\\bifEmpty ?\\{ ?)\$")
        val list = Regex("\"([A-Z][a-z][^\"\$]*)\" to \"|listOf\\(\"([A-Z][a-z][^\"\$]*)\"")
        val membership = Regex("\\bin \$")
        val loop = Regex("\\bfor ?\\((?:[^()]|\\([^()]*\\))* in \$")
        val word = Regex("[A-Za-z]{2,}")
        val capitalised = Regex("^[A-Z][a-z]")
        val whenSubject = Regex("\\bwhen ?\\(\$")
        return source.lines().filterNot { line -> line.trim().let { it.startsWith("//") || it.startsWith("*") || it.startsWith("/*") } || "l10n-ok:" in line }
            .flatMap { line ->
                Literals(line).all().mapNotNull { (start, end, text) ->
                    val prefix = line.substring(0, start)
                    val call = shown.find(prefix) ?: if (failures) failure.find(prefix) else null
                    val arm = branch.find(prefix)
                    when {
                        call != null && word.containsMatchIn(text) -> line.substring(call.range.first, end)
                        arm != null && capitalised.containsMatchIn(text) && !whenSubject.containsMatchIn(prefix.substring(0, arm.range.first)) ->
                            line.substring(arm.range.first, end)
                        else -> null
                    }
                } + list.findAll(line).filterNot { match ->
                    val before = line.substring(0, match.range.first)
                    membership.containsMatchIn(before) && !loop.containsMatchIn(before)
                }.map { it.value }.toList()
            }
    }

    @Test fun theStrayScanFindsEnglishAndSkipsMarkedIds() {
        assertEquals(listOf("Text(\"Speaker notes\""), strays("Text(\"Speaker notes\")\nText(stringResource(R.string.deck_save))"))
        assertEquals(emptyList<String>(), strays("listOf(\"Normal\", \"Outline\") // l10n-ok: view-mode ids"))
    }

    @Test fun theStrayScanFindsEnglishInTemplates() {
        assertEquals(1, strays("Text(\"\${start} · \${duration} ms\")").size)
        assertEquals(1, strays("Text(\"Go to slide \${n + 1}\")").size)
        assertEquals(1, strays("Text(\"\${item.optString(\"a\")} \${item.optInt(\"b\")} ms\")").size)
        assertEquals(emptyList<String>(), strays("Text(\"\${index + 1}. \${title}\")"))
        assertEquals(emptyList<String>(), strays("contentDescription = \"\$label \$code\""))
    }

    @Test fun theStrayScanFindsEnglishOnBranches() {
        assertEquals(listOf("if(notes) \"Hide notes\"", "else \"Notes\""), strays("Text(if(notes) \"Hide notes\" else \"Notes\")"))
        assertEquals(1, strays("Text(name ?: \"Untitled\")").size)
        assertEquals(1, strays("Text(text.ifEmpty { \"Empty\" })").size)
        assertEquals(2, strays("Text(if(item.optBoolean(\"on\")) \"Show\" else \"Hide\")").size)
        assertEquals(emptyList<String>(), strays("val a = if(on) \"true\" else \"false\""))
        assertEquals(emptyList<String>(), strays("val tool = when(if(force) \"Select\" else touchTool) {"))
    }

    @Test fun theStrayScanSkipsAMembershipTest() {
        assertEquals(emptyList<String>(), strays("if(busy || touchTool in listOf(\"Pan\",\"Pen\")) return"))
        assertEquals(emptyList<String>(), strays("val busy = tool in listOf(\"Pan\", \"Pen\")"))
        assertEquals(1, strays("val rows = listOf(\"Speaker notes\", \"x\")").size)
    }

    @Test fun theStrayScanFindsALoopOverEnglish() {
        assertEquals(1, strays("for (name in listOf(\"Bold\", \"Italic\")) Text(name)").size)
        assertEquals(1, strays("for ((i, name) in listOf(\"Bold\", \"Italic\").withIndex()) Text(name)").size)
    }

    @Test fun theStrayScanFindsFailureMessages() {
        assertEquals(1, strays("require(ok) { \"Complete \$label.\" }").size)
        assertEquals(1, strays("check(count > 0) { \"Audio output stopped.\" }").size)
        assertEquals(1, strays("val s = session ?: error(\"Open a presentation first.\")").size)
        assertEquals(1, strays("throw IllegalArgumentException(\"Enter a number for \$label.\")").size)
        assertEquals(1, strays("throw IllegalStateException(\"Presentation closed.\")").size)
        assertEquals(emptyList<String>(), strays("require(ok) { messages.required(label) }"))
        assertEquals(emptyList<String>(), strays("model.error(\"x\")"))
        assertEquals(emptyList<String>(), strays("error(\"Presentation closed.\") // l10n-ok: said to the model"))
        assertEquals(emptyList<String>(), strays("val s = session ?: error(\"Open a presentation first.\")", failures = false))
        assertEquals(1, strays("Text(\"Speaker notes\")", failures = false).size)
    }

    /** slides_strings.py ANDROID_ENGINE_BOUNDARY: their failure messages are the engine boundary's (iOS DeckWorker's twins). */
    private val engineBoundary = setOf("DeckSession.kt", "DeckModel.kt", "AskHold.kt")

    /** S4: no English left in the Slides code; every word comes from strings_decks.xml (scripts/office/slides_strings.py §4). */
    @Test fun noEnglishLiteralsInTheSlidesCode() {
        val found = File(main, "java/com/usesenko/app/decks").walkTopDown()
            .filter { it.extension == "kt" && it.name != "SlideCatalogNameIds.kt" }
            .flatMap { file -> strays(file.readText(), failures = file.name !in engineBoundary).map { "${file.name}: $it" } }.toList()
        assertTrue("English literals:\n" + found.joinToString("\n"), found.isEmpty())
    }
}
