package com.usesenko.app.code.core

/**
 * The engine's lines for one buffer, fetched a run at a time (SE_LINES) and kept only near what is on screen. The
 * editor never holds the document: it reads lines from here, and after each command [apply] moves the lines the change
 * didn't touch instead of fetching them again. Past [keepLimit] lines, every read (a plain [line] too) drops what is
 * outside the focus window ([prefetch]: the visible lines plus a page each way) and the run just read.
 *
 * Lines the engine's parse hasn't reached yet come back `styled: false`: such a line keeps the highlighted copy already
 * kept for the same text and is asked for again ([hasUnstyled], the editor's style pump) until styled. A line equal to
 * the one kept stays the same object, so the editor keeps its layout. Used on the main thread only. iOS twin:
 * Code/Core/CodeLineCache.swift.
 */
class CodeLineCache(
    lineCount: Int,
    page: Int = 200,
    private val fetch: (first: Int, count: Int, budgetMs: Int) -> List<CodeStyledLine>,
    /** A line's whole text, uncut (a copy of a very long line); null: the cached text is whole. */
    private val fullText: ((Int) -> String)? = null,
) {
    /** A cache over any line source (tests count the calls); reads ask for no parse work. */
    constructor(lineCount: Int, page: Int = 200, fetch: (first: Int, count: Int) -> List<CodeStyledLine>) :
        this(lineCount, page, { first, count, _ -> fetch(first, count) }, null)

    /** A cache over one buffer of [session]; [lineCount] from the open's Info. */
    constructor(session: CodeSession, buffer: Long, lineCount: Int, page: Int = 200) : this(
        lineCount = lineCount,
        page = page,
        fetch = { first, count, budget -> session.lines(buffer, first, count, budgetMs = budget) },
        fullText = { line -> session.lines(buffer, line, 1, maxCols = null, budgetMs = 0).firstOrNull()?.text ?: "" },
    )

    /** The buffer's line count (an empty file has one empty line). */
    var lineCount: Int = maxOf(1, lineCount)
        private set
    val page: Int = maxOf(1, page)
    private var lines = HashMap<Int, CodeStyledLine>()
    /** Lines kept while the engine's parse still runs: asked for again until styled. */
    private val unstyled = HashSet<Int>()
    /** The window [prefetch] last filled: kept when lines are dropped. */
    private var focus: IntRange? = null

    /** Past this many cached lines, the cache drops lines outside the focus window and the run just read. */
    val keepLimit: Int get() = page * 6
    /** SE_LINES calls made so far, and lines kept now (tests check both stay bounded). */
    var fetches = 0
        private set
    val cachedLines: Int get() = lines.size

    /** Whether any line of [range] still waits for its highlights. */
    fun hasUnstyled(range: IntRange): Boolean = unstyled.any { it in range }

    /**
     * Line [index], fetching the run of missing lines around it (at most [RUN] lines, inside its page) in one call;
     * null past the end or when the engine refuses.
     */
    fun line(index: Int): CodeStyledLine? {
        if (index < 0 || index >= lineCount) return null
        lines[index]?.let { return it }
        val pageStart = index - index % page
        val pageEnd = minOf(pageStart + page, lineCount)
        var first = index
        while (first > pageStart && index - first < RUN / 2 && lines[first - 1] == null) first -= 1
        var end = index + 1
        while (end < pageEnd && end - first < RUN && lines[end] == null) end += 1
        load(first, end, budget = 0)
        val line = lines[index]
        if (lines.size > keepLimit) evict(keeping = first until end)
        return line
    }

    /** Line [index]'s whole text, uncut: a line cut for drawing is read again whole (a copy). */
    fun wholeText(index: Int): String {
        val line = line(index) ?: return ""
        val full = fullText
        if (!line.isCut || full == null) return line.text
        return runCatching { full(index) }.getOrDefault(line.text)
    }

    /** The missing lines of [range] only (the first frame of a file draws these before anything around them). */
    fun ensure(range: IntRange) {
        if (range.isEmpty()) return
        val high = minOf(range.last, lineCount - 1)
        var index = maxOf(0, range.first)
        while (index <= high) {
            if (lines[index] != null) { index += 1; continue }
            var end = index + 1
            while (end <= high && lines[end] == null && end - index < page) end += 1
            load(index, end, budget = 0)
            index = end
        }
        // A jump far from the focus window (a long scroll between frames) keeps what is near [range] only.
        if (lines.size > keepLimit) evict(keeping = maxOf(0, range.first - page)..(range.last + page))
    }

    /**
     * Fetches the missing lines of [range] plus a page each way, and forgets lines far from it once many are kept. With
     * a hysteresis: while [range] and half a page each side are kept, nothing is fetched, so a scroll fetches a page
     * every half page rather than a line per new line.
     */
    fun prefetch(range: IntRange) {
        if (range.isEmpty()) return
        val near = maxOf(0, range.first - page / 2)..minOf(range.last + page / 2, lineCount - 1)
        if (near.all { lines[it] != null }) return
        val low = maxOf(0, range.first - page)
        val high = minOf(range.last.toLong() + page, lineCount.toLong() - 1).toInt()
        if (low > high) return
        var index = low
        while (index <= high) {
            if (lines[index] != null) { index += 1; continue }
            var end = index + 1
            while (end <= high && lines[end] == null && end - index < page) end += 1
            load(index, end, budget = 0)
            index = end
        }
        focus = low..high
        if (lines.size > keepLimit) evict(keeping = null)
    }

    /** Drops every line outside the focus window and [keeping]. */
    private fun evict(keeping: IntRange?) {
        val window = focus
        lines.keys.retainAll { key -> (window != null && key in window) || (keeping != null && key in keeping) }
        unstyled.retainAll { it in lines }
    }

    /**
     * An engine change: lines `first until first+removed` are now `first until first+inserted`; the new ones are fetched
     * when read, every later line moves by the difference.
     */
    fun apply(change: CodeLineChange) {
        val removedEnd = change.first + change.removed
        val delta = change.inserted - change.removed
        val moved = HashMap<Int, CodeStyledLine>(lines.size * 2)
        for ((index, line) in lines) {
            if (index < change.first) moved[index] = line
            else if (index >= removedEnd) moved[index + delta] = line
        }
        lines = moved
        val shifted = unstyled.mapNotNull { if (it < change.first) it else if (it >= removedEnd) it + delta else null }
        unstyled.clear()
        unstyled += shifted
        focus = null
        lineCount = maxOf(1, lineCount + delta)
    }

    /**
     * Fetches [range] again (highlights of lines after an edit can change; the style pump with [budgetMs] of parsing).
     * Returns whether any line differs from what was kept. When one does, lines kept outside [range] are dropped too
     * ([dropOthers]; not for the pump, which only fills in highlights): an edit that changes how later lines are
     * highlighted (typing a comment opener) would otherwise leave them in their old colours until evicted.
     */
    fun refresh(range: IntRange, budgetMs: Int = 0, dropOthers: Boolean = true): Boolean {
        if (range.first >= lineCount || range.isEmpty()) return false
        val first = maxOf(0, range.first)
        val end = minOf(range.last + 1, lineCount)
        val before = (first until end).map { lines[it] }
        load(first, end, budgetMs)
        val changed = (first until end).withIndex().any { (offset, index) -> lines[index] !== before[offset] }
        if (changed && dropOthers) {
            lines.keys.retainAll { it in first until end }
            unstyled.retainAll { it in lines }
            focus = null
        }
        return changed
    }

    /** Forgets every line (a reload, a whole-buffer change): the buffer now has [lineCount] lines. */
    fun reset(lineCount: Int) {
        lines = HashMap()
        unstyled.clear()
        focus = null
        this.lineCount = maxOf(1, lineCount)
    }

    /**
     * One SE_LINES call. A line equal to the one kept keeps the kept object; a line still waiting for highlights keeps
     * the highlighted copy kept for the same text (drawn as it was, never final), else it is kept plain until styled.
     */
    private fun load(first: Int, end: Int, budget: Int) {
        if (end <= first) return
        fetches += 1
        val fetched = try {
            fetch(first, end - first, budget)
        } catch (refused: Exception) {
            return
        }
        fetched.forEachIndexed { offset, line ->
            val index = first + offset
            val kept = lines[index]
            if (line.styled) {
                if (kept != line) lines[index] = line
                unstyled -= index
            } else {
                if (kept == null || kept.text != line.text) lines[index] = line
                // A cut line is drawn plain whatever its spans: nothing to wait for.
                if (!line.isCut) unstyled += index
            }
        }
    }

    companion object {
        /** Lines a single read fetches around a missing one (the IME's and the caret's reads). */
        const val RUN = 64
        /** The style pump's parse slice per frame (ms). */
        const val PUMP_BUDGET_MS = 6
    }
}
