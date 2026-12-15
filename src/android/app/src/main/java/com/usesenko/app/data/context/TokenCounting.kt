package com.usesenko.app.data

import android.content.Context
import android.graphics.BitmapFactory
import java.io.InputStream
import java.util.Base64
import java.util.PriorityQueue
import java.util.regex.Pattern
import kotlin.math.ceil
import kotlin.math.max

object BPETokenizer {
    const val TOKENS_PER_MESSAGE = 3
    const val TOKENS_PER_REPLY = 3
    @Volatile private var vocabulary: Map<String, Int>? = null

    // The cl100k_base pre-tokenisation pattern, with `\s` spelled out as the
    // Unicode White_Space set so the JVM and Android's ICU engine agree
    // without relying on UNICODE_CHARACTER_CLASS.
    private const val WS = "\\t\\n\\u000B\\f\\r \\u0085\\u00A0\\u1680\\u2000-\\u200A\\u2028\\u2029\\u202F\\u205F\\u3000"
    private val PIECES: Pattern = Pattern.compile(
        "'(?:[sdmtSDMT\\u017F]|[lL][lL]|[vV][eE]|[rR][eE])" +
            "|[^\\r\\n\\p{L}\\p{N}]?+\\p{L}+" +
            "|\\p{N}{1,3}" +
            "| ?[^$WS\\p{L}\\p{N}]++[\\r\\n]*" +
            "|[$WS]*[\\r\\n]" +
            "|[$WS]+(?![^$WS])" +
            "|[$WS]+",
    )

    /**
     * cl100k token count: split with the cl100k pattern, then merge each
     * piece's bytes by lowest rank (leftmost on ties). Final pieces missing
     * from the vocabulary count zero. Without a vocabulary, roughly one token
     * per three UTF-16 units.
     */
    fun countTokens(text: String): Int {
        if (text.isEmpty()) return 0
        val ranks = vocabulary ?: return estimateWithoutVocabulary(text)
        var total = 0
        val matcher = PIECES.matcher(text)
        while (matcher.find()) {
            total += countPiece(text.substring(matcher.start(), matcher.end()).toByteArray(Charsets.UTF_8), ranks)
        }
        return total
    }

    private fun estimateWithoutVocabulary(text: String): Int {
        var units = 0
        var offset = 0
        while (offset < text.length) {
            // The fallback consumes two UTF-16 units after any high surrogate.
            offset += if (text[offset].isHighSurrogate()) 2 else 1
            units++
        }
        return max(1, units / 3)
    }

    private fun key(bytes: ByteArray, from: Int, to: Int) = String(bytes, from, to - from, Charsets.ISO_8859_1)

    /**
     * Byte-pair merge of one piece. Parts are a linked list over byte offsets;
     * a heap ordered by (rank, start) yields the same merges as a repeated
     * leftmost-lowest scan in O(n log n), so long runs stay cheap.
     */
    private fun countPiece(bytes: ByteArray, ranks: Map<String, Int>): Int {
        val n = bytes.size
        if (n == 0) return 0
        if (ranks.containsKey(key(bytes, 0, n))) return 1
        val next = IntArray(n) { it + 1 }
        val prev = IntArray(n) { it - 1 }
        val alive = BooleanArray(n) { true }
        fun pairRank(i: Int): Int? {
            val j = next[i]
            return if (j >= n) null else ranks[key(bytes, i, next[j])]
        }
        val heap = PriorityQueue<Long>()
        fun push(i: Int) { pairRank(i)?.let { heap.add((it.toLong() shl 32) or i.toLong()) } }
        for (i in 0 until n - 1) push(i)
        while (heap.isNotEmpty()) {
            val entry = heap.poll()
            val i = entry.toInt()
            val rank = (entry ushr 32).toInt()
            if (!alive[i] || pairRank(i) != rank) continue
            val j = next[i]
            alive[j] = false
            next[i] = next[j]
            if (next[i] < n) prev[next[i]] = i
            push(i)
            if (prev[i] >= 0) push(prev[i])
        }
        var count = 0
        var i = 0
        while (i < n) {
            if (ranks.containsKey(key(bytes, i, next[i]))) count++
            i = next[i]
        }
        return count
    }

    /**
     * Loads `<base64 bytes> <rank>` lines from the app assets. The first
     * nonempty vocabulary stays; a missing or empty one can be retried.
     * Malformed lines are skipped.
     */
    @Synchronized
    fun loadVocabularyFromAssets(context: Context, fileName: String = "cl100k_base.tiktoken"): Boolean {
        if (vocabulary != null) return true
        return try {
            context.assets.open(fileName).use { loadVocabulary(it) }
        } catch (_: Exception) { false }
    }

    @Synchronized
    internal fun loadVocabulary(stream: InputStream): Boolean {
        if (vocabulary != null) return true
        val loaded = HashMap<String, Int>(131_072)
        val decoder = Base64.getDecoder()
        stream.bufferedReader().useLines { lines ->
            lines.forEach { line ->
                val separator = line.indexOf(' ')
                if (separator > 0) {
                    val rank = line.substring(separator + 1).trim().toIntOrNull()
                    if (rank != null) runCatching {
                        loaded[decoder.decode(line.substring(0, separator)).toString(Charsets.ISO_8859_1)] = rank
                    }
                }
            }
        }
        if (loaded.isEmpty()) return false
        vocabulary = loaded
        return true
    }

    fun countImageTokens(data: ByteArray): Int {
        if (data.isEmpty()) return 0
        val dimensions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, dimensions)
        if (dimensions.outWidth <= 0 || dimensions.outHeight <= 0) return 1000
        val scale = minOf(1f, 2048f / max(dimensions.outWidth, dimensions.outHeight))
        return max(85, ceil(dimensions.outWidth * scale / 32).toInt() * ceil(dimensions.outHeight * scale / 32).toInt())
    }
}
