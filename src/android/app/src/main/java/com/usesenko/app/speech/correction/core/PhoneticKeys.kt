package com.usesenko.app.speech.correction

import android.os.Build
import java.util.Locale

interface PhoneticNormalizer {
    val locale: String
    fun normalize(text: String): String
}

object PhoneticNormalizerRegistry {
    fun normalizedLocaleKey(locale: String): String = locale.substringBefore('-').substringBefore('_').lowercase(Locale.ROOT)
    fun normalizer(locale: String): PhoneticNormalizer? =
        if (normalizedLocaleKey(locale) == "zh") PinyinNormalizer else null
}

object PinyinNormalizer : PhoneticNormalizer {
    override val locale: String = "zh"
    private val transliterator by lazy {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
            runCatching {
                android.icu.text.Transliterator.getInstance("Han-Latin; NFD; [:Nonspacing Mark:] Remove; Lower")
            }.getOrNull()
        else null
    }

    private val whitespace = Regex("\\s+")

    override fun normalize(text: String): String {
        val trimmed = text.trim()
        if (trimmed.isEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return ""
        val engine = transliterator ?: return ""
        // ICU transliterators are not thread-safe; candidate retrieval normalises from several IO coroutines.
        val latin = synchronized(engine) { engine.transliterate(trimmed) }
        return latin.lowercase(Locale.ROOT).replace(whitespace, "")
    }

    fun similarity(a: String, b: String): Double = if (a.isEmpty() && b.isEmpty()) 1.0
        else 1.0 - levenshtein(a, b).toDouble() / maxOf(a.length, b.length)

    /** Two DP rows avoid allocating a full matrix for character distance. */
    fun levenshtein(a: String, b: String): Int {
        if (a == b) return 0
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length
        val (longer, shorter) = if (a.length >= b.length) a to b else b to a
        var previous = IntArray(shorter.length + 1) { it }
        var current = IntArray(shorter.length + 1)
        for (i in 1..longer.length) {
            current[0] = i
            for (j in 1..shorter.length) {
                val substitution = previous[j - 1] + if (longer[i - 1] == shorter[j - 1]) 0 else 1
                current[j] = minOf(previous[j] + 1, current[j - 1] + 1, substitution)
            }
            val swap = previous; previous = current; current = swap
        }
        return previous[shorter.length]
    }
}
