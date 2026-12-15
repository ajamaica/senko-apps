package com.usesenko.app.code.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import com.usesenko.app.code.core.CodeDiagnostic
import com.usesenko.app.code.core.CodeDiagnosticsAnswer
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.senko.CodeDiagnosticsSource

/**
 * The open files' diagnostics, as the engine has them (SE_LSP_DIAGNOSTICS: positions moved with edits and clamped into
 * the open text). Read again, off the main thread, when the language service says they changed and shortly after an edit
 * to a file that has some; with no server running they are simply absent. Feeds the editor's underlines and gutter dots,
 * the status line's counts, Problems and the hover card, and is the conversation chip's [CodeDiagnosticsSource]. Messages
 * are the server's text: shown plain (CodeUntrustedText), never logged. Main thread. iOS twin: Code/UI/CodeDiagnostics.swift.
 */
class CodeDiagnosticsModel : CodeDiagnosticsSource {
    /** Problems' rows for one file. */
    data class Group(val path: String, val items: List<CodeDiagnostic>)

    data class Counts(val errors: Int = 0, val warnings: Int = 0, /** Info and hints. */ val others: Int = 0) {
        val isEmpty: Boolean get() = errors == 0 && warnings == 0 && others == 0
        val total: Int get() = errors + warnings + others
    }

    /** What the engine answered (every file it knows). */
    var all by mutableStateOf(emptyList<CodeDiagnostic>())
        private set
    /** The engine cut the list (2,000, or 1,000 in a file). */
    var truncated by mutableStateOf(false)
        private set
    /** The open tabs' paths, in tab order: only these files' diagnostics show. */
    var openPaths by mutableStateOf(emptyList<String>())

    fun set(answer: CodeDiagnosticsAnswer?) {
        all = answer?.diagnostics ?: emptyList()
        truncated = answer?.truncated ?: false
    }

    /** [path]'s diagnostics in text order (only while it is open). */
    fun file(path: String): List<CodeDiagnostic> {
        if (path !in openPaths) return emptyList()
        return all.filter { it.path == path }.sortedWith(compareBy<CodeDiagnostic> { it.start }.thenBy { it.end }.thenBy { it.severity })
    }

    /** Problems: open files with diagnostics, files with errors first (then tab order), each file's worst first, then in text order. */
    val groups: List<Group>
        get() {
            val open = HashMap<String, Int>()
            openPaths.forEachIndexed { index, path -> open.putIfAbsent(path, index) }
            return all.filter { it.path in open }.groupBy { it.path }
                .map { (path, items) -> Group(path, items.sortedWith(compareBy<CodeDiagnostic> { it.severity }.thenBy { it.start }.thenBy { it.end })) }
                .sortedWith(compareBy<Group> { group -> if (group.items.any { it.severity == CodeDiagnostic.Severity.ERROR }) 0 else 1 }
                    .thenBy { open[it.path] ?: 0 })
        }

    /** The open files' counts. */
    val counts: Counts
        get() {
            val open = openPaths.toSet()
            var errors = 0
            var warnings = 0
            var others = 0
            for (item in all) {
                if (item.path !in open) continue
                when (item.severity) {
                    CodeDiagnostic.Severity.ERROR -> errors += 1
                    CodeDiagnostic.Severity.WARNING -> warnings += 1
                    else -> others += 1
                }
            }
            return Counts(errors, warnings, others)
        }

    /** The first, worst diagnostic on 1-based [line] of [path] (the chip's source). */
    override fun diagnostic(path: String, line: Int): CodeDiagnostic? =
        file(path).filter { it.start.line + 1 == line }.minWithOrNull(compareBy<CodeDiagnostic> { it.severity }.thenBy { it.start })

    /** The diagnostics at [pos] in [path] (the hover card's): those whose range holds it, worst first. */
    fun at(path: String, pos: CodePos): List<CodeDiagnostic> = file(path).filter { it.start <= pos && pos <= it.end }.sortedBy { it.severity }

    /** The editor's marks for [path], in text order. */
    fun marks(path: String): List<CodeDiagnosticMark> = file(path).map { CodeDiagnosticMark(it.start, it.end, it.severity, it.stale) }

    companion object {
        /**
         * "2 errors, 3 warnings" (notes when there is nothing else), null with none; [plural] gives a counted phrase
         * (the app's plurals), so this stays testable on the JVM.
         */
        fun label(counts: Counts, plural: (CodeDiagnostic.Severity, Int) -> String): String? {
            val parts = ArrayList<String>()
            if (counts.errors > 0) parts += plural(CodeDiagnostic.Severity.ERROR, counts.errors)
            if (counts.warnings > 0) parts += plural(CodeDiagnostic.Severity.WARNING, counts.warnings)
            if (parts.isEmpty() && counts.others > 0) parts += plural(CodeDiagnostic.Severity.INFO, counts.others)
            // l10n-ok: a list separator between two counts.
            return if (parts.isEmpty()) null else parts.joinToString(", ")
        }
    }
}

/** One underline in the editor (the active file's diagnostic, in text order). */
data class CodeDiagnosticMark(val start: CodePos, val end: CodePos, val severity: CodeDiagnostic.Severity, val stale: Boolean)

/**
 * What one frame draws of the active file's diagnostics, bounded by the visible lines whatever the server sent: the marks
 * overlapping the screen are found by an interval lookup over the marks' running maximum end line ([reach], binary
 * search), each is clamped to the visible lines, the columns each covers on a line are merged per (severity, stale), and
 * at most [MAX_PER_LINE] ranges are kept per line and key (past that they collapse into one), so a whole-file diagnostic or
 * 1,000 overlapping ones never cost more than the visible lines. The drawing then measures only the merged ends.
 */
object CodeDiagnosticSpans {
    /** Ranges kept per line and (severity, stale) before they collapse into one. */
    const val MAX_PER_LINE = 32

    /** One merged underline on [line] from [start] to [end] (UTF-16; equal for an empty range, drawn one character wide). */
    data class Span(val line: Int, val start: Int, val end: Int, val severity: CodeDiagnostic.Severity, val stale: Boolean)

    class Frame(val spans: List<Span>, /** Each visible line's worst severity (its gutter dot). */ val dots: Map<Int, CodeDiagnostic.Severity>)

    /** The running maximum of the marks' end lines (the marks are in start order). */
    fun reach(marks: List<CodeDiagnosticMark>): IntArray {
        val out = IntArray(marks.size)
        var max = -1
        for (i in marks.indices) {
            max = maxOf(max, marks[i].end.line)
            out[i] = max
        }
        return out
    }

    /** The first mark whose reach gets to [line]: every mark before it ends above [line]. */
    fun first(reach: IntArray, line: Int): Int {
        var low = 0
        var high = reach.size
        while (low < high) {
            val mid = (low + high) ushr 1
            if (reach[mid] < line) low = mid + 1 else high = mid
        }
        return low
    }

    private class Bucket {
        /** Merges overlapping and touching ranges in place (a busy linter line keeps its gaps). */
        fun compact() {
            val order = (0 until count).sortedWith(compareBy<Int> { starts[it] }.thenBy { ends[it] })
            val s = IntArray(count) { starts[order[it]] }
            val e = IntArray(count) { ends[order[it]] }
            var n = 0
            for (i in 0 until count) {
                if (n > 0 && s[i] <= ends[n - 1]) { ends[n - 1] = maxOf(ends[n - 1], e[i]); continue }
                starts[n] = s[i]; ends[n] = e[i]; n += 1
            }
            count = n
        }

        var whole = false
        val starts = IntArray(MAX_PER_LINE + 1)
        val ends = IntArray(MAX_PER_LINE + 1)
        var count = 0

        fun add(start: Int, end: Int, length: Int) {
            if (whole) return
            if (start == 0 && end >= length && length > 0) { whole = true; count = 0; return }
            starts[count] = start
            ends[count] = end
            count += 1
            if (count > MAX_PER_LINE) compact()
            if (count > MAX_PER_LINE) {
                // Still too many apart: one range from the first start to the last end (bounded work, the underline still shows).
                var s = Int.MAX_VALUE
                var e = 0
                for (i in 0 until count) { s = minOf(s, starts[i]); e = maxOf(e, ends[i]) }
                starts[0] = s
                ends[0] = e
                count = 1
            }
        }
    }

    /** The merged spans and gutter dots of [marks] on [visible] lines ([lineLength]: a line's length in UTF-16 units). */
    fun frame(marks: List<CodeDiagnosticMark>, reach: IntArray, visible: IntRange, lineLength: (Int) -> Int): Frame {
        if (marks.isEmpty() || visible.isEmpty() || reach.size != marks.size) return Frame(emptyList(), emptyMap())
        val firstLine = visible.first
        val lastLine = visible.last
        val lines = lastLine - firstLine + 1
        val keys = CodeDiagnostic.Severity.entries.size * 2
        val buckets = arrayOfNulls<Bucket>(lines * keys)
        val lengths = IntArray(lines) { -1 }
        val dots = arrayOfNulls<CodeDiagnostic.Severity>(lines)
        var index = first(reach, firstLine)
        while (index < marks.size) {
            val mark = marks[index]
            index += 1
            if (mark.start.line > lastLine) break
            if (mark.end.line < firstLine) continue
            val key = mark.severity.ordinal * 2 + if (mark.stale) 1 else 0
            val from = maxOf(mark.start.line, firstLine)
            val to = minOf(mark.end.line, lastLine)
            for (line in from..to) {
                // A mark that ends at the very start of a later line doesn't reach into that line.
                if (line == mark.end.line && line > mark.start.line && mark.end.col == 0) continue
                val slot = line - firstLine
                val length = lengths[slot].takeIf { it >= 0 } ?: lineLength(line).also { lengths[slot] = it }
                val start = if (line == mark.start.line) minOf(mark.start.col, length) else 0
                val end = if (line == mark.end.line) minOf(mark.end.col, length).coerceAtLeast(start) else length
                val bucket = buckets[slot * keys + key] ?: Bucket().also { buckets[slot * keys + key] = it }
                bucket.add(start, end, length)
                val worst = dots[slot]
                if (worst == null || mark.severity < worst) dots[slot] = mark.severity
            }
        }
        val spans = ArrayList<Span>()
        for (slot in 0 until lines) for (key in 0 until keys) {
            val bucket = buckets[slot * keys + key] ?: continue
            val line = firstLine + slot
            val severity = CodeDiagnostic.Severity.entries[key / 2]
            val stale = key % 2 == 1
            if (bucket.whole) { spans += Span(line, 0, lengths[slot], severity, stale); continue }
            val order = (0 until bucket.count).sortedWith(compareBy<Int> { bucket.starts[it] }.thenBy { bucket.ends[it] })
            var s = -1
            var e = -1
            for (i in order) {
                val a = bucket.starts[i]
                val b = bucket.ends[i]
                // Touching or overlapping ranges merge.
                if (s >= 0 && a <= e) { e = maxOf(e, b); continue }
                if (s >= 0) spans += Span(line, s, e, severity, stale)
                s = a
                e = b
            }
            if (s >= 0) spans += Span(line, s, e, severity, stale)
        }
        val dotMap = HashMap<Int, CodeDiagnostic.Severity>()
        for (slot in 0 until lines) dots[slot]?.let { dotMap[firstLine + slot] = it }
        return Frame(spans, dotMap)
    }
}

/** The severity's colour in the editor (error: the theme's error red; warning: amber; info: blue; hint: [hint]). */
internal fun CodeDiagnostic.Severity.color(dark: Boolean, hint: Color): Color = when (this) {
    // style: exception (Markdown and code: the editor's diagnostic squiggle and gutter colours, a code palette)
    CodeDiagnostic.Severity.ERROR -> if (dark) Color(0xFFF2B8B5) else Color(0xFFB3261E)
    // style: exception (Markdown and code: the editor's diagnostic squiggle and gutter colours, a code palette)
    CodeDiagnostic.Severity.WARNING -> if (dark) Color(0xFFE9C46F) else Color(0xFF8A5300)
    // style: exception (Markdown and code: the editor's diagnostic squiggle and gutter colours, a code palette)
    CodeDiagnostic.Severity.INFO -> if (dark) Color(0xFF93BAE9) else Color(0xFF2F578A)
    CodeDiagnostic.Severity.HINT -> hint
}
