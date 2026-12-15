package com.usesenko.app.speech.correction

import android.content.Context
import android.util.Log
import com.usesenko.app.R

object VocabularyFilter {
    data class ScoreBreakdown(var backgroundRank: Int = 0, var posTag: Int = 0, var hasLatinOrDigit: Int = 0, var lengthOk: Int = 0) {
        val total: Int get() = backgroundRank + posTag + hasLatinOrDigit + lengthOk
    }
    sealed interface Decision {
        data class Accepted(val score: Int, val breakdown: ScoreBreakdown) : Decision
        data class Rejected(val reason: String) : Decision
    }

    fun evaluate(term: String, posTag: String?, rank: (String) -> Int?): Decision {
        val rejection = when {
            StopWords.contains(term) -> "stopword_blacklist"
            term.length < 2 -> "too_short"
            term.length > 12 -> "too_long"
            term.none { it.isLetterOrDigit() && it !in '0'..'9' } -> "no_lexical_content"
            else -> null
        }
        if (rejection != null) return Decision.Rejected(rejection)
        val background = rank(term)
        val score = ScoreBreakdown(
            backgroundRank = if (background == null || background > VoiceCorrectionConfig.VOCAB_BACKGROUND_RANK_THRESHOLD) 2 else 0,
            posTag = if (posTag in setOf("nr", "ns", "nz", "nt")) 2 else 0,
            hasLatinOrDigit = if (term.any { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' }) 1 else 0,
            lengthOk = if (term.length in 2..6) 1 else 0,
        )
        return if (score.total >= VoiceCorrectionConfig.VOCAB_MIN_SCORE) Decision.Accepted(score.total, score)
            else Decision.Rejected("low_score(${score.total})")
    }

    fun candidates(text: String, posTag: (String) -> List<Pair<String, String>>, segment: (String) -> List<String>): List<Triple<String, Int, String?>> {
        val tags = runCatching { posTag(text) }.getOrDefault(emptyList())
        val tokens: List<Pair<String, String?>> = tags.ifEmpty { runCatching { segment(text) }.getOrDefault(emptyList()).map { it to null } }
        val counts = linkedMapOf<String, Pair<Int, String?>>()
        tokens.forEach { (term, tag) -> counts[term] = ((counts[term]?.first ?: 0) + 1) to tag }
        return counts.map { (term, entry) -> Triple(term, entry.first, entry.second) }
    }
}

class BackgroundWordFrequency private constructor(private val ranks: Map<String, Int>) {
    fun rank(of: String): Int? = ranks[of]
    val size: Int get() = ranks.size

    companion object {
        @Volatile private var instance: BackgroundWordFrequency? = null
        fun getInstance(context: Context): BackgroundWordFrequency = instance ?: synchronized(this) {
            instance ?: BackgroundWordFrequency(load(context.applicationContext)).also { instance = it }
        }
        private fun load(context: Context): Map<String, Int> = try {
            context.resources.openRawResource(R.raw.zh_background_wordfreq).bufferedReader().useLines(::parse)
        } catch (error: Exception) {
            Log.w("VoiceVocabulary", "Unable to load background word ranks: ${error.javaClass.simpleName}")
            emptyMap()
        }

        internal fun parse(lines: Sequence<String>): Map<String, Int> = buildMap {
            lines.forEach { line ->
                val text = line.trim()
                if (text.isNotEmpty() && !text.startsWith('#')) {
                    val fields = text.split(Regex("\\s+"))
                    if (fields.size >= 2) fields[1].toIntOrNull()?.let { put(fields[0], it) }
                }
            }
        }
    }
}
