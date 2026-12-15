package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.TextPosition
import com.usesenko.app.ui.chat.TextShardId

/**
 * SenkoTextKit selection decisions that need no layout: what a long-press selects, how endpoints in
 * different shards are ordered, and what text a selection copies. Shards are looked up through the
 * functions the caller passes, so a shard that scrolled away (unregistered) simply answers null.
 */
internal object SelectionRules {

    private val stops = setOf('。', '？', '！', '；', '：', '，', '、', '.', '?', '!', ';', ':', ',', '\n', '\r')

    /**
     * The clause a long-press at [offset] selects: from just after the previous stop (Latin or CJK
     * punctuation, or a line break) up to and including the next one, without surrounding whitespace.
     * Word granularity is too fine on CJK text (one glyph), so a clause is the unit. When that comes out
     * empty, the single character under the press. (0, 0) for empty text.
     */
    fun clauseAt(text: String, offset: Int): Pair<Int, Int> {
        if (text.isEmpty()) return 0 to 0
        val len = text.length
        val at = offset.coerceIn(0, len)
        var lo = at.coerceAtMost(len - 1)
        while (lo > 0 && text[lo - 1] !in stops) lo--
        while (lo < len && text[lo].isWhitespace()) lo++
        var hi = at
        while (hi < len && text[hi] !in stops) hi++
        if (hi < len) hi++
        while (hi > lo && text[hi - 1].isWhitespace()) hi--
        if (hi > lo) return lo to hi
        val single = at.coerceIn(0, len - 1)
        return single to (single + 1).coerceAtMost(len)
    }

    /** A table cell selects whole, minus surrounding whitespace; null when it is blank. */
    fun wholeCell(text: String): Pair<Int, Int>? {
        val start = text.indexOfFirst { !it.isWhitespace() }
        if (start < 0) return null
        return start to text.indexOfLast { !it.isWhitespace() } + 1
    }

    /**
     * Document position baked into a shard id ("mdblock:<block>:<index>" → index): the integer after the
     * last ':'. It orders shards even when one has scrolled away. Null when there is none, which is also
     * the case for MdText's "<base>#<n>" ids.
     */
    fun orderKey(id: TextShardId): Int? {
        val colon = id.shardId.lastIndexOf(':')
        return if (colon < 0) null else id.shardId.substring(colon + 1).toIntOrNull()
    }

    /**
     * Endpoints in reading order. Same shard: by offset. Same message with order keys: by key. Otherwise
     * by window y of the two shards, which needs both on screen; null when one is not.
     */
    fun ordered(a: TextPosition, b: TextPosition, windowY: (TextShardId) -> Float?): Pair<TextPosition, TextPosition>? {
        if (a.shard == b.shard) return if (a.charOffset <= b.charOffset) a to b else b to a
        val ka = orderKey(a.shard)
        val kb = orderKey(b.shard)
        if (ka != null && kb != null && a.shard.messageId == b.shard.messageId) return if (ka <= kb) a to b else b to a
        val ya = windowY(a.shard) ?: return null
        val yb = windowY(b.shard) ?: return null
        return if (ya <= yb) a to b else b to a
    }

    /** Whether shard [m] lies between shards [a] and [b] (inclusive), by order key or else by window y. */
    fun isBetween(a: TextShardId, b: TextShardId, m: TextShardId, windowY: (TextShardId) -> Float?): Boolean {
        val ka = orderKey(a)
        val kb = orderKey(b)
        val km = orderKey(m)
        if (ka != null && kb != null && km != null && a.messageId == b.messageId && m.messageId == a.messageId) {
            return km in minOf(ka, kb)..maxOf(ka, kb)
        }
        val ya = windowY(a) ?: return false
        val yb = windowY(b) ?: return false
        val ym = windowY(m) ?: return false
        return ym in minOf(ya, yb)..maxOf(ya, yb)
    }

    /** Whether [pos] is inside the selection from [first] to [last] (reading order, inclusive). */
    fun contains(first: TextPosition, last: TextPosition, pos: TextPosition, between: (TextShardId) -> Boolean): Boolean {
        if (first.shard == last.shard) return pos.shard == first.shard && pos.charOffset in first.charOffset..last.charOffset
        return when (pos.shard) {
            first.shard -> pos.charOffset >= first.charOffset
            last.shard -> pos.charOffset <= last.charOffset
            else -> between(pos.shard)
        }
    }

    /** The substring of [text] between two offsets, clamped, in either order. */
    fun slice(text: String, a: Int, b: Int): String {
        val x = a.coerceIn(0, text.length)
        val y = b.coerceIn(0, text.length)
        return text.substring(minOf(x, y), maxOf(x, y))
    }

    /**
     * Text of a selection across shards: the shards on screen, top to bottom ([onScreen]), from the first
     * endpoint's offset to the last endpoint's, joined by line breaks. Shards between that are not on
     * screen are not part of it; see [spliceAcrossBlocks] for blocks that never were shards.
     */
    fun walk(first: TextPosition, last: TextPosition, onScreen: List<Pair<TextShardId, String>>): String {
        val sb = StringBuilder()
        var started = false
        for ((id, text) in onScreen) {
            when (id) {
                first.shard -> {
                    sb.append(text, first.charOffset.coerceIn(0, text.length), text.length)
                    started = true
                }
                last.shard -> {
                    if (started) sb.append('\n')
                    sb.append(text, 0, last.charOffset.coerceIn(0, text.length))
                    return sb.toString()
                }
                else -> if (started) sb.append('\n').append(text)
            }
        }
        return sb.toString()
    }

    private const val ANCHOR_CHARS = 24
    private val tableDelimiter = Regex("""(?m)^\s*\|?\s*:?-{3,}.*\|""")

    /**
     * Code blocks, tables and display math render without shards, so a walk across them loses them. For a
     * selection inside one message whose markdown is known, the markdown between the selection's two ends
     * (located by up to 24 characters of selected text at each end) is the better answer, but only when
     * it really crosses such a block; across plain prose the walk is exact and free of markup. Null when
     * the walk should stand.
     */
    fun spliceAcrossBlocks(markdown: String?, firstText: String?, lastText: String?, first: TextPosition, last: TextPosition): String? {
        val md = markdown?.takeIf { it.isNotEmpty() } ?: return null
        if (firstText == null || lastText == null) return null
        val head = anchor(firstText.substring(first.charOffset.coerceIn(0, firstText.length)), fromStart = true)
        val tail = anchor(lastText.substring(0, last.charOffset.coerceIn(0, lastText.length)), fromStart = false)
        if (head.isEmpty() || tail.isEmpty()) return null
        val start = md.indexOf(head).takeIf { it >= 0 } ?: return null
        val tailAt = md.indexOf(tail, start + head.length).takeIf { it >= 0 } ?: return null
        val end = tailAt + tail.length
        if (end <= start) return null
        val slice = md.substring(start, end)
        val crossesBlock = slice.contains("```") || slice.contains("~~~") || slice.contains("$$") || tableDelimiter.containsMatchIn(slice)
        return slice.takeIf { crossesBlock }
    }

    private fun anchor(selected: String, fromStart: Boolean): String {
        val t = selected.trim()
        return when {
            t.length <= ANCHOR_CHARS -> t
            fromStart -> t.take(ANCHOR_CHARS)
            else -> t.takeLast(ANCHOR_CHARS)
        }
    }
}
