package com.usesenko.app.ui.chat.text

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.buildAnnotatedString

/**
 * Least-recently-used map bounded by a [budget] of "size" units ([sizeOf] per entry) instead of an
 * entry count. Reads refresh recency. After every put the eldest entries are dropped until the total
 * fits, but never below [minEntries] entries: with 1, a single oversized entry is still kept (its first
 * computation was the expensive one); with 0 it is dropped again, which is android.util.LruCache's rule.
 * Not thread-safe; callers lock.
 */
internal class BudgetLru<K, V>(
    private val budget: Long,
    private val minEntries: Int,
    private val sizeOf: (K, V) -> Long,
) {
    private val map = LinkedHashMap<K, V>(64, 0.75f, true)

    var total: Long = 0
        private set

    val size: Int get() = map.size

    operator fun get(key: K): V? = map[key]

    operator fun set(key: K, value: V) {
        map.put(key, value)?.let { total -= sizeOf(key, it).coerceAtLeast(0) }
        total += sizeOf(key, value).coerceAtLeast(0)
        trimTo(budget)
    }

    fun remove(key: K): V? = map.remove(key)?.also { total -= sizeOf(key, it).coerceAtLeast(0) }

    fun clear() {
        map.clear()
        total = 0
    }

    private fun trimTo(limit: Long) {
        val entries = map.entries.iterator()
        while (total > limit && map.size > minEntries && entries.hasNext()) {
            val eldest = entries.next()
            total -= sizeOf(eldest.key, eldest.value).coerceAtLeast(0)
            entries.remove()
        }
    }
}

/** Where markdown performance diagnostics go (AppLogger, INFO). Swappable so tests can listen. */
internal object MarkdownDiagnostics {
    @Volatile
    var sink: (tag: String, line: String) -> Unit = { tag, line -> com.usesenko.app.logging.AppLogger.info(tag, line) }

    /** Parses at or above this many milliseconds are reported, with the thread they ran on. */
    const val SLOW_PARSE_MS = 80L

    /** "main" on the UI thread (a parse that escaped every off-main path), else the thread's name. */
    private fun threadLabel(): String =
        if (android.os.Looper.getMainLooper()?.isCurrentThread == true) "main" else Thread.currentThread().name

    fun slowParse(layer: String, chars: Int, ms: Long, extra: String = "") {
        if (ms < SLOW_PARSE_MS) return
        sink("JankDiag", "[JankDiag] slow markdown parse layer=$layer chars=$chars ms=$ms thread=${threadLabel()}$extra")
    }
}

/**
 * Aggregate timing of the live tail's off-main parse: one summary line per [FLUSH_TICKS] ticks with
 * the average and worst parse time and the fragment length (worst since the last line).
 */
internal object StreamRenderProfiler {
    private const val FLUSH_TICKS = 20
    private var ticks = 0
    private var sumMs = 0.0
    private var worstMs = 0.0
    private var lastLen = 0
    private var longestLen = 0

    @Synchronized
    fun recordParse(fragLen: Int, ms: Double) {
        ticks++
        sumMs += ms
        worstMs = maxOf(worstMs, ms)
        lastLen = fragLen
        longestLen = maxOf(longestLen, fragLen)
        if (ticks < FLUSH_TICKS) return
        MarkdownDiagnostics.sink(
            "StreamRender",
            "[StreamRender] ticks=$ticks fragLen=$lastLen(max=$longestLen) " +
                "parseMs avg=${"%.1f".format(sumMs / ticks)} max=${"%.1f".format(worstMs)}",
        )
        ticks = 0
        sumMs = 0.0
        worstMs = 0.0
        longestLen = 0
    }
}

/**
 * Process-wide memo of the markdown parses, so composition (main thread) only ever reads results the
 * streaming path computed off-main, and scrolling back to a reply or reopening a session re-parses
 * nothing. Keys are the source text (plus the palette for spans); values are immutable, so sharing
 * them across threads is safe. Each cache holds about two million source characters.
 *
 * Locks guard only the map access, never a parse: a slow parse must not block a hit on another key.
 * Two threads missing the same key both compute it, which is harmless.
 */
internal object MarkdownParseCache {

    private const val CHARS_PER_CACHE = 2_000_000L

    /** Below this length a live paragraph is parsed whole; splitting would cost more than it saves. */
    private const val INCREMENTAL_MIN_CHARS = 1_500

    private val spans = BudgetLru<Pair<String, MarkdownColors>, AnnotatedString>(CHARS_PER_CACHE, 1) { k, _ -> k.first.length.toLong() }
    /** Spans with bare URLs linked, for display; [spans] stays the parser's plain output. */
    private val linkedSpans = BudgetLru<Pair<String, MarkdownColors>, AnnotatedString>(CHARS_PER_CACHE, 1) { k, _ -> k.first.length.toLong() }
    private val formulas = BudgetLru<String, List<String>>(CHARS_PER_CACHE, 1) { k, _ -> k.length.toLong() }
    private val parsedBlocks = BudgetLru<String, List<MdBlock>>(CHARS_PER_CACHE, 1) { k, _ -> k.length.toLong() }

    private inline fun <K, V> BudgetLru<K, V>.memo(key: K, layer: String, chars: Int, compute: () -> V): V {
        synchronized(this) { this[key] }?.let { return it }
        val started = System.nanoTime()
        val value = compute()
        MarkdownDiagnostics.slowParse(layer, chars, (System.nanoTime() - started) / 1_000_000)
        synchronized(this) { this[key] = value }
        return value
    }

    fun inline(text: String, colors: MarkdownColors, autolink: Boolean = false): AnnotatedString =
        (if (autolink) linkedSpans else spans).memo(text to colors, "inline", text.length) {
            InlineMarkdown.parse(text, colors, autolink)
        }

    fun mathLatex(text: String): List<String> =
        formulas.memo(text, "math", text.length) { InlineMath.collect(text) }

    /**
     * The live tail's spans: the closed prefix (up to [InlineMath.safeSplitOffset]) comes from the cache,
     * only the open suffix is scanned again. Equal to [inline] by construction of the split point.
     */
    fun inlineIncremental(text: String, colors: MarkdownColors, autolink: Boolean = false): AnnotatedString {
        val cache = if (autolink) linkedSpans else spans
        synchronized(cache) { cache[text to colors] }?.let { return it }
        val cut = if (text.length < INCREMENTAL_MIN_CHARS) 0 else InlineMath.safeSplitOffset(text)
        if (cut <= 0) return inline(text, colors, autolink)
        val head = inline(text.substring(0, cut), colors, autolink)
        val started = System.nanoTime()
        val tail = InlineMarkdown.parse(text.substring(cut), colors, autolink)
        MarkdownDiagnostics.slowParse("inline-incr", text.length - cut, (System.nanoTime() - started) / 1_000_000)
        return buildAnnotatedString {
            append(head)
            append(tail)
        }
    }

    /** The live tail's formulas, reusing the closed prefix's list. Same contract as [mathLatex]. */
    fun mathLatexIncremental(text: String): List<String> {
        synchronized(formulas) { formulas[text] }?.let { return it }
        val cut = if (text.length < INCREMENTAL_MIN_CHARS) 0 else InlineMath.safeSplitOffset(text)
        if (cut <= 0) return mathLatex(text)
        val head = mathLatex(text.substring(0, cut))
        val tail = InlineMath.collect(text.substring(cut))
        return if (tail.isEmpty()) head else head + tail
    }

    /** Cached blocks of a finished fragment, without computing anything on a miss. */
    fun cachedBlocks(raw: String): List<MdBlock>? = synchronized(parsedBlocks) { parsedBlocks[raw] }

    /** Hands the live parse to the frozen path, so a fragment that just finished renders without a flash. */
    fun putBlocks(raw: String, blocks: List<MdBlock>) {
        synchronized(parsedBlocks) { parsedBlocks[raw] = blocks }
    }

    /** Blocks of a finished fragment, parsed on the calling thread on a miss. */
    fun blocks(raw: String): List<MdBlock> {
        synchronized(parsedBlocks) { parsedBlocks[raw] }?.let { return it }
        val started = System.nanoTime()
        val value = MarkdownBlockParser.parse(raw)
        MarkdownDiagnostics.slowParse("blocks", raw.length, (System.nanoTime() - started) / 1_000_000, " blocks=${value.size}")
        synchronized(parsedBlocks) { parsedBlocks[raw] = value }
        return value
    }

    /** Computes every span list (as displayed, links included) and formula list [blocks] will ask for. */
    fun prewarm(blocks: List<MdBlock>, colors: MarkdownColors) {
        for (block in blocks) block.forEachInlineText { text -> inline(text, colors, autolink = true); mathLatex(text) }
    }

    /**
     * Prewarm for a live reply: everything but the last block normally; a paragraph tail through the
     * incremental path, stored under its plain key so the main-thread read is an exact hit; any other
     * tail block normally.
     */
    fun prewarmLive(blocks: List<MdBlock>, colors: MarkdownColors) {
        if (blocks.size > 1) prewarm(blocks.dropLast(1), colors)
        val last = blocks.lastOrNull() ?: return
        if (last !is MdBlock.Paragraph) {
            prewarm(listOf(last), colors)
            return
        }
        val tailSpans = inlineIncremental(last.raw, colors, autolink = true)
        synchronized(linkedSpans) { linkedSpans[last.raw to colors] = tailSpans }
        val tailMath = mathLatexIncremental(last.raw)
        synchronized(formulas) { formulas[last.raw] = tailMath }
    }
}
