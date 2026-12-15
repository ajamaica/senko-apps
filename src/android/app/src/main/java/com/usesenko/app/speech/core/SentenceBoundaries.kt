package com.usesenko.app.speech

/** Incrementally consumes complete utterances while retaining an unfinished suffix. */
object SpeechSentenceSplitter {
    val SENTENCE_ENDERS: Set<Char> = setOf('.', '!', '?', '。', '！', '？', '\n')

    fun isIntraNumberSeparator(text: CharSequence, idx: Int): Boolean =
        idx > 0 && idx < text.lastIndex && text[idx] in ".," &&
            text[idx - 1].isDigit() && text[idx + 1].isDigit()

    fun extractCompleteSentences(buffer: StringBuilder, streaming: Boolean = true): List<String> {
        // Index each kind of boundary once. Repeatedly searching the remaining text
        // for an absent fence would otherwise rescan a long reply for every sentence.
        val fences = mutableListOf<Int>()
        val endings = mutableListOf<Int>()
        val pauses = mutableListOf<Int>()
        for (position in buffer.indices) {
            if (buffer.startsWith("```", position)) fences.add(position)
            val character = buffer[position]
            val numberContinuation = isIntraNumberSeparator(buffer, position)
            val pendingNumber = streaming && position == buffer.lastIndex &&
                position > 0 && buffer[position - 1].isDigit() && character in ".,"
            if (!numberContinuation && !pendingNumber && character in SENTENCE_ENDERS) endings.add(position)
            if (!numberContinuation && !pendingNumber && character in ",，、:：") pauses.add(position)
        }
        val sentences = mutableListOf<String>()
        var consumed = 0
        fun next(values: List<Int>, start: Int): Int? = values.getOrNull(lowerBound(values, start))
        fun clause(limit: Int): Int? {
            val first = lowerBound(pauses, consumed)
            val lastInWindow = lowerBound(pauses, minOf(limit, consumed + 60)) - 1
            return if (lastInWindow >= first) pauses[lastInWindow]
                else pauses.getOrNull(first)?.takeIf { it < limit }
        }
        fun emit(end: Int) {
            buffer.substring(consumed, end).trim().takeIf(String::isNotEmpty)?.let(sentences::add)
            consumed = end
        }
        while (consumed < buffer.length) {
            val fence = next(fences, consumed)
            val ender = next(endings, consumed)
            if (fence != null && (ender == null || fence < ender)) {
                val pause = if (fence - consumed >= 60) clause(fence) else null
                if (pause != null) {
                    emit(pause + 1)
                    continue
                }
                val closing = next(fences, fence + 3)
                if (closing == null && streaming) break
                emit(fence)
                consumed = closing?.plus(3) ?: buffer.length
                continue
            }
            val available = (ender?.plus(1) ?: buffer.length) - consumed
            val pause = if (available >= 60) clause(ender ?: buffer.length) else null
            val boundary = pause?.plus(1) ?: ender?.plus(1) ?: break
            emit(boundary)
        }
        buffer.delete(0, consumed)
        return sentences
    }

    private fun lowerBound(positions: List<Int>, target: Int): Int {
        var begin = 0
        var end = positions.size
        while (begin < end) {
            val middle = begin + (end - begin) / 2
            if (positions[middle] < target) begin = middle + 1 else end = middle
        }
        return begin
    }
}
