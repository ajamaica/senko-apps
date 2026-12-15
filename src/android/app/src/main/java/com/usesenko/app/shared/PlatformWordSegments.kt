package com.usesenko.app.shared

import android.icu.text.BreakIterator
import java.util.Locale

internal object SystemSegmentEngine {
    fun segment(text: String): List<String> = collectWords(text)

    fun segmentForSearch(text: String): List<String> = collectWords(text)

    private fun collectWords(text: String): List<String> {
        if (text.isBlank()) return emptyList()

        val boundaries = BreakIterator.getWordInstance(Locale.getDefault())
        boundaries.setText(text)
        val words = ArrayList<String>()
        var from = boundaries.first()
        while (true) {
            val until = boundaries.next()
            if (until == BreakIterator.DONE) return words

            val candidate = text.substring(from, until)
            if (candidate.any { character -> character.isLetterOrDigit() }) {
                words.add(candidate)
            }
            from = until
        }
    }
}
