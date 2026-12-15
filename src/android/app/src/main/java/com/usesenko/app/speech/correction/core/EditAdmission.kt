package com.usesenko.app.speech.correction

import java.util.Locale

/** Admits local recognition mistakes, keeping rewording out of learned evidence. */
object CorrectionAdmission {
    object Config {
        const val PHONETIC_SIMILARITY = 0.6
        const val MAX_EDIT_LOCALITY = 0.6
        /**
         * Longest span, in characters, that counts as a term. A term may be the whole sentence
         * (a word typed alone and then fixed), so the locality guard skips it and the sound checks
         * decide. Counted in UTF-16 units; iOS counts characters, which only differs outside the BMP.
         */
        const val MAX_TERM_LENGTH = 6
        const val MAX_ACRONYM_LENGTH_FRACTION = 0.9
        const val LATIN_SKELETON_SIMILARITY = 0.30
    }

    sealed class Verdict {
        data class Homophone(val sim: Double) : Verdict()
        object Acronym : Verdict()
        object DigitNorm : Verdict()
        object LatinPhonetic : Verdict()
        data class RejectedReword(val sim: Double) : Verdict()
        object RejectedReorder : Verdict()
        data class RejectedTooGlobal(val locality: Double) : Verdict()
        val isAdmitted: Boolean get() = this is Homophone || this === Acronym || this === DigitNorm || this === LatinPhonetic
        val reason: String get() = when (this) {
            is Homophone -> "homophone(sim=${decimal(sim)})"
            Acronym -> "acronym"
            DigitNorm -> "digit_norm"
            LatinPhonetic -> "latin_phonetic"
            is RejectedReword -> "reword(sim=${decimal(sim)})"
            RejectedReorder -> "reorder"
            is RejectedTooGlobal -> "too_global(loc=${decimal(locality)})"
        }
    }

    fun judge(from: String, to: String, normalizer: PhoneticNormalizer, sentenceLength: Int): Verdict {
        val before = from.trim()
        val after = to.trim()
        val spanLength = maxOf(before.length, after.length)
        if (spanLength > Config.MAX_TERM_LENGTH) {
            val locality = if (sentenceLength <= 0) 1.0 else spanLength.toDouble() / sentenceLength
            if (locality > Config.MAX_EDIT_LOCALITY) return Verdict.RejectedTooGlobal(locality)
        }
        if (isPureReorder(before, after)) return Verdict.RejectedReorder
        val a = normalizer.normalize(before)
        val b = normalizer.normalize(after)
        val similarity = PinyinNormalizer.similarity(a, b)
        return when {
            a.isNotEmpty() && similarity >= Config.PHONETIC_SIMILARITY -> Verdict.Homophone(similarity)
            isDigitTermNormalization(before, after) -> Verdict.DigitNorm
            isAcronymRelated(a, b) -> Verdict.Acronym
            isLatinOrigin(before) && isLatinOrigin(after) && isLatinPhoneticSimilar(a, b) -> Verdict.LatinPhonetic
            else -> Verdict.RejectedReword(similarity)
        }
    }

    fun isPureReorder(a: String, b: String): Boolean = a != b &&
        a.filterNot(Char::isWhitespace).toList().sorted() == b.filterNot(Char::isWhitespace).toList().sorted()

    fun isAcronymRelated(keyA: String, keyB: String): Boolean {
        val short = if (keyA.length <= keyB.length) keyA else keyB
        val long = if (keyA.length <= keyB.length) keyB else keyA
        if (short.isEmpty() || short.length.toDouble() / long.length >= Config.MAX_ACRONYM_LENGTH_FRACTION) return false
        var matched = 0
        for (character in long) {
            if (character == short[matched]) matched++
            if (matched == short.length) return true
        }
        return false
    }

    fun isDigitTermNormalization(a: String, b: String): Boolean {
        val numerals = "零一二三四五六七八九十百千万两"
        fun chinese(value: String) = value.any { it in numerals }
        fun digits(value: String) = value.any { it in '0'..'9' }
        return (chinese(a) && !chinese(b) && digits(b)) || (chinese(b) && !chinese(a) && digits(a))
    }

    fun isLatinOrigin(s: String): Boolean = s.any { it in 'a'..'z' || it in 'A'..'Z' } &&
        s.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it.isWhitespace() || it in "-_." }

    fun isLatinPhoneticSimilar(keyA: String, keyB: String): Boolean {
        val vowels = Regex("[aeiou]+")
        val a = keyA.lowercase(Locale.ROOT)
        val b = keyB.lowercase(Locale.ROOT)
        val groups = vowels.findAll(a).count()
        if (groups == 0 || groups != vowels.findAll(b).count()) return false
        val left = a.filterNot { it in "aeiou" }
        val right = b.filterNot { it in "aeiou" }
        return left.isNotEmpty() && right.isNotEmpty() && left.zip(right).any { it.first == it.second } &&
            PinyinNormalizer.similarity(left, right) >= Config.LATIN_SKELETON_SIMILARITY
    }

    private fun decimal(value: Double): String = String.format(Locale.ROOT, "%.2f", value)
}
