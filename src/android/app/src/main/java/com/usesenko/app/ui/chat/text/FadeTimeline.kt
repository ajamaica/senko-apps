package com.usesenko.app.ui.chat.text

/**
 * Word-by-word fade-in of streamed text (iOS TextFadeAnimator).
 *
 * Each time the text grows, the new words get a fade that starts after a small per-word stagger, so a
 * flushed batch reads as words landing left to right. Words are runs of non-whitespace; trailing
 * punctuation stays with its word. Text that is not an extension of what was seen is a different
 * block: everything resets and nothing fades. When a burst would put more than [MAX_WORDS] words in
 * flight, all fading stops and the text is simply shown.
 *
 * Pure logic over storage the caller supplies: the composable passes snapshot-state collections so
 * that reading [active] and [alphaOf] while drawing subscribes to every fade frame, and runs a frame
 * loop that calls [advance].
 */
internal class FadeTimeline(
    private val words: MutableList<Word> = ArrayList(),
    private val alphaByStart: MutableMap<Int, Float> = HashMap(),
    private val clockNanos: () -> Long = System::nanoTime,
) {

    /** One word range and when its fade starts. */
    class Word(val start: Int, val end: Int, val startsAtNanos: Long, val delayMs: Long)

    /** The text seen so far; what lies beyond it in the next text is new. */
    var seen: String = ""
        private set

    /** Words still fading, in text order. */
    val active: List<Word> get() = words

    fun ingest(text: String) {
        if (text == seen) return
        if (!text.startsWith(seen)) {
            reset()
            seen = text
            return
        }
        val base = seen.length
        seen = text
        val fresh = wordRanges(text, base)
        if (fresh.isEmpty()) return
        if (fresh.size + words.size > MAX_WORDS) {
            reset()
            return
        }
        val stagger = minOf(PER_WORD_STAGGER_MS, STAGGER_WINDOW_MS / fresh.size)
        fresh.forEachIndexed { index, (start, end) ->
            words += Word(start, end, clockNanos(), index * stagger)
        }
    }

    /**
     * Moves every fade to [nowNanos]; finished words leave the active set. Returns whether anything is
     * still fading.
     */
    fun advance(nowNanos: Long): Boolean {
        if (words.isEmpty()) return false
        val done = ArrayList<Int>()
        words.forEachIndexed { index, word ->
            val alpha = alphaAt(word, nowNanos)
            alphaByStart[word.start] = alpha
            if (alpha >= 1f) done += index
        }
        for (index in done.asReversed()) alphaByStart.remove(words.removeAt(index).start)
        return words.isNotEmpty()
    }

    /** Current opacity of an active word: 0 until its first [advance]. */
    fun alphaOf(word: Word): Float = alphaByStart[word.start] ?: 0f

    private fun reset() {
        words.clear()
        alphaByStart.clear()
    }

    companion object {
        const val DURATION_MS = 350L
        const val STAGGER_WINDOW_MS = 300L
        const val PER_WORD_STAGGER_MS = 90L
        const val MAX_WORDS = 160

        /** Ease-out cubic over [DURATION_MS], after the word's delay. */
        fun alphaAt(word: Word, nowNanos: Long): Float {
            val elapsed = (nowNanos - word.startsAtNanos) / 1_000_000L - word.delayMs
            if (elapsed <= 0) return 0f
            if (elapsed >= DURATION_MS) return 1f
            val remaining = 1f - elapsed.toFloat() / DURATION_MS
            return 1f - remaining * remaining * remaining
        }

        /** Non-whitespace runs of [text] from [from] on, as absolute [start, end) ranges. */
        fun wordRanges(text: String, from: Int): List<Pair<Int, Int>> {
            val ranges = ArrayList<Pair<Int, Int>>()
            var start = -1
            for (i in from until text.length) {
                val blank = text[i].isWhitespace()
                if (!blank && start < 0) start = i
                if (blank && start >= 0) {
                    ranges += start to i
                    start = -1
                }
            }
            if (start >= 0) ranges += start to text.length
            return ranges
        }
    }
}
