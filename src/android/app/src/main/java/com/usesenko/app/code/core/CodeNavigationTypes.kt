package com.usesenko.app.code.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull

// Go to definition and find references (Phase 5 Task 7c): the engine's answers as the editor reads them (senko_code.h,
// SE_LSP_REQUEST "definition" / "references", SE_LSP_PEEK), the per-window back/forward history, and the read-only peek of
// a file outside the project. Every text here that came from a server (previews, a peeked file's text, a file name) is
// untrusted: shown plain with hidden characters visible, never logged (no toString prints it), never handed to Senko.
// iOS twin: Code/Core/CodeNavigationTypes.swift.

/** One place a definition or references answer names. */
sealed interface CodeLocation {
    val range: CodeLspRange

    /** A project file (project-relative path), the range in it, and the line it starts on (the engine's, ≤ 200 characters). */
    data class Project(val path: String, override val range: CodeLspRange, val preview: String?) : CodeLocation {
        override fun toString(): String = "Project(redacted)"
    }

    /** A file outside the project: an opaque token for SE_LSP_PEEK (that client's only) and its file name. Never previewed. */
    data class External(val token: String, val name: String, override val range: CodeLspRange) : CodeLocation {
        override fun toString(): String = "External(redacted)"
    }
}

/**
 * `{"locations","truncated","dropped"}`: at most 2,000 ([truncated] when the server sent more); [dropped] counts the
 * locations Senko doesn't follow. A location that doesn't read is dropped here too, and counted.
 */
data class CodeLocationsAnswer(val locations: List<CodeLocation>, val truncated: Boolean = false, val dropped: Int = 0) {
    override fun toString(): String = "CodeLocationsAnswer(${locations.size}, $truncated, $dropped)"

    companion object {
        const val MAX_LISTED = 2_000

        /** Null when the answer isn't a locations object (a JSON null is an empty answer). */
        fun of(element: JsonElement?): CodeLocationsAnswer? {
            if (element == null || element is JsonNull) return CodeLocationsAnswer(emptyList())
            val obj = element as? JsonObject ?: return null
            val raw = obj["locations"] as? JsonArray ?: return null
            val read = raw.mapNotNull(::location)
            val truncated = ((obj["truncated"] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull ?: false) || read.size > MAX_LISTED
            val dropped = maxOf(0, (obj["dropped"] as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull ?: 0) + (raw.size - read.size)
            return CodeLocationsAnswer(read.take(MAX_LISTED), truncated, dropped)
        }

        private fun location(element: JsonElement): CodeLocation? {
            val obj = element as? JsonObject ?: return null
            val range = CodeLspRange.of(obj["range"]) ?: return null
            obj["path"].str()?.takeIf { it.isNotEmpty() }?.let { return CodeLocation.Project(it, range, obj["preview"].str()) }
            val token = obj["external"].str()?.takeIf { it.isNotEmpty() } ?: return null
            val name = obj["name"].str() ?: return null
            return CodeLocation.External(token, name, range)
        }
    }
}

/** A definition or references answer on the locations panel: which request, the client that answered (its tokens are its own), the rows grouped once. */
class CodeLocationsShown(val kind: Kind, val client: Long?, val answer: CodeLocationsAnswer) {
    enum class Kind { DEFINITIONS, REFERENCES }

    /** The rows by file, in order of first appearance: project files first, outside files after. [path] null: outside ([name] is its file name). */
    class Group(val key: String, val path: String?, val name: String, val rows: List<Pair<Int, CodeLocation>>) {
        override fun toString(): String = "Group(${rows.size})"
    }

    val groups: List<Group> = grouped(answer)

    override fun toString(): String = "CodeLocationsShown($kind)"

    private companion object {
        fun grouped(answer: CodeLocationsAnswer): List<Group> {
            val order = ArrayList<String>()
            val rows = HashMap<String, MutableList<Pair<Int, CodeLocation>>>()
            val names = HashMap<String, Pair<String?, String>>()
            answer.locations.forEachIndexed { number, location ->
                val key = when (location) {
                    is CodeLocation.Project -> ("p:" + location.path).also { names[it] = location.path to location.path }
                    is CodeLocation.External -> ("x:" + location.token).also { names[it] = null to location.name }
                }
                if (key !in rows) order += key
                rows.getOrPut(key) { ArrayList() } += number to location
            }
            val sorted = order.filter { it.startsWith("p:") } + order.filter { it.startsWith("x:") }
            return sorted.map { key -> Group(key, names[key]?.first, names[key]?.second ?: "", rows[key].orEmpty()) }
        }
    }
}

/** One place in the per-window navigation history: a project file and where its caret was. */
data class CodeNavigationStep(val path: String, val selection: CodeSel, val scrollLine: Int) {
    override fun toString(): String = "CodeNavigationStep(redacted)"
}

/**
 * Back and forward through the places definitions took the person, per window (one per workspace): a jump records where
 * it left from; Back returns there and keeps the place it left for Forward; a new jump clears Forward. Bounded. A step
 * whose file can no longer be opened is dropped ([drop]). iOS twin: CodeNavigationHistory.
 */
class CodeNavigationHistory {
    var back: List<CodeNavigationStep> = emptyList()
        private set
    var forward: List<CodeNavigationStep> = emptyList()
        private set

    val canGoBack: Boolean get() = back.isNotEmpty()
    val canGoForward: Boolean get() = forward.isNotEmpty()

    /** A jump left [from]: it goes on the back list (not twice in a row), and Forward is forgotten. */
    fun leave(from: CodeNavigationStep) {
        if (back.lastOrNull() != from) back = back + from
        if (back.size > LIMIT) back = back.takeLast(LIMIT)
        forward = emptyList()
    }

    /** Back from [current]: the place to show, [current] kept for Forward. Null with nothing to go back to. */
    fun goBack(current: CodeNavigationStep?): CodeNavigationStep? {
        val step = back.lastOrNull() ?: return null
        back = back.dropLast(1)
        if (current != null) forward = forward + current
        return step
    }

    /** Forward from [current]: the place to show, [current] kept for Back. */
    fun goForward(current: CodeNavigationStep?): CodeNavigationStep? {
        val step = forward.lastOrNull() ?: return null
        forward = forward.dropLast(1)
        if (current != null) back = back + current
        return step
    }

    /**
     * The travel to [step] (from Back when [back]) opened it: that very step leaves its list (a jump that landed while it
     * opened keeps its own step) and [current] goes on the other one.
     */
    fun travelled(step: CodeNavigationStep, current: CodeNavigationStep?, back: Boolean) {
        drop(step, fromBack = back)
        if (current == null) return
        if (back) forward = forward + current else back(current)
    }

    private fun back(step: CodeNavigationStep) {
        back = back + step
        if (back.size > LIMIT) back = back.takeLast(LIMIT)
    }

    /** A step whose file is gone: it leaves the history (every later Back would fail on it). */
    fun drop(step: CodeNavigationStep, fromBack: Boolean) {
        fun without(list: List<CodeNavigationStep>): List<CodeNavigationStep> {
            val at = list.lastIndexOf(step)
            return if (at < 0) list else list.filterIndexed { index, _ -> index != at }
        }
        if (fromBack) back = without(back) else forward = without(forward)
    }

    /** A file moved or was renamed: its steps follow it. */
    fun renamed(from: String, to: String) {
        fun move(step: CodeNavigationStep) =
            if (codePathIsWithin(step.path, from)) step.copy(path = to + step.path.substring(from.length)) else step
        back = back.map(::move)
        forward = forward.map(::move)
    }

    companion object {
        const val LIMIT = 50
    }
}

/**
 * A file outside the project, read from the build machine by the person's tap (SE_LSP_PEEK): shown read-only as plain
 * text, never saved, never added to the project, never searchable by Senko's tools, never in any context sent to Senko,
 * gone when its tab closes. One at a time.
 */
class CodePeekTab(val name: String, val range: CodeLspRange, val state: State, val id: Long = nextId()) {
    sealed interface State {
        data object Loading : State
        /** The file's lines as drawn (every hidden, bidi or control character a visible escape, tabs as spaces) and the range in them. */
        class Ready(val lines: List<String>, val selection: CodeSel) : State {
            override fun toString(): String = "Ready(${lines.size})"
        }
        /** Why it can't be shown (a sentence of Senko's). */
        class Failed(val code: String) : State {
            override fun toString(): String = "Failed($code)"
        }
    }

    fun with(state: State) = CodePeekTab(name, range, state, id)

    override fun toString(): String = "CodePeekTab($state)"

    companion object {
        /** The engine reads at most 1 MiB; never more is kept here, whatever an answer holds. */
        const val MAX_BYTES = 1 shl 20
        private var counter = 0L
        @Synchronized private fun nextId(): Long = ++counter

        /**
         * [text] as the peek draws it, line by line: cut at [MAX_BYTES], CRLF/CR as LF, every hidden character escaped
         * ([CodeUntrustedText]), so what is drawn is what the file holds; and [range] moved onto the drawn columns.
         */
        fun shown(text: String, range: CodeLspRange): Pair<List<String>, CodeSel> {
            val kept = CodeUntrustedText.prefix(text, MAX_BYTES)
            val raw = kept.replace("\r\n", "\n").replace("\r", "\n").split('\n')
            fun place(point: CodePos): CodePos {
                val line = minOf(point.line, raw.size - 1)
                val col = if (point.line > line) raw[line].length else point.col
                return CodePos(line, shownColumn(col, raw[line]))
            }
            return raw.map(::shownLine) to CodeSel(place(range.start), place(range.end))
        }

        /** One line as drawn (no line breaks in it). */
        fun shownLine(line: String): String = CodeUntrustedText.shown(line, MAX_BYTES)

        /** The drawn column of [col] (UTF-16) on [line]: the escapes before it move it. */
        fun shownColumn(col: Int, line: String): Int {
            var end = col.coerceIn(0, line.length)
            if (end in 1 until line.length && Character.isLowSurrogate(line[end])) end -= 1
            return shownLine(line.substring(0, end)).length
        }
    }
}
