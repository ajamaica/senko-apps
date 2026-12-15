package com.usesenko.app.speech.correction

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PhoneticNormalizerTest {
    private val threshold = VoiceCorrectionConfig.PHONETIC_SIMILARITY_THRESHOLD

    @Test
    fun localesFoldToTheirLanguage() {
        mapOf("zh" to "zh", "zh-Hans" to "zh", "zh_CN" to "zh", "zh-Hant" to "zh", "en-US" to "en").forEach { (locale, key) ->
            assertEquals(locale, key, PhoneticNormalizerRegistry.normalizedLocaleKey(locale))
        }
    }

    @Test
    fun onlyChineseHasANormalizer() {
        mapOf("zh-Hans" to true, "en-US" to false, "ja" to false).forEach { (locale, present) ->
            assertEquals(locale, present, PhoneticNormalizerRegistry.normalizer(locale) != null)
        }
    }

    @Test
    fun editDistance() {
        listOf(
            Triple("abc", "abc", 0),
            Triple("", "abc", 3),
            Triple("abc", "", 3),
            Triple("zhangsan", "zhangshan", 1),
        ).forEach { (a, b, distance) -> assertEquals("$a/$b", distance, PinyinNormalizer.levenshtein(a, b)) }
    }

    @Test
    fun similarity() {
        assertEquals(1.0, PinyinNormalizer.similarity("", ""), 0.0001)
        assertEquals(1.0, PinyinNormalizer.similarity("abc", "abc"), 0.0001)
        assertEquals(0.0, PinyinNormalizer.similarity("abc", ""), 0.0001)
        assertTrue(PinyinNormalizer.similarity("zhangshan", "zhangsan") >= threshold)
        assertTrue(PinyinNormalizer.similarity("chifan", "kandianying") < threshold)
    }

    @Test
    fun confidenceWeighsNegativeFeedbackDouble() {
        assertEquals(1.0, VoiceCorrectionDb.confidence(3, 0), 0.0001)
        assertEquals(0.6, VoiceCorrectionDb.confidence(3, 1), 0.0001)
        assertEquals(0.5, VoiceCorrectionDb.confidence(0, 0), 0.0001)
        assertTrue(VoiceCorrectionDb.confidence(1, 3) < VoiceCorrectionConfig.MIN_CONFUSION_CONFIDENCE)
    }

    @Test
    fun variantsRoundTripThroughJson() {
        val variants = listOf("张山", "章三")
        assertEquals(variants, VoiceCorrectionDb.decodeVariants(VoiceCorrectionDb.encodeVariants(variants)))
    }

    @Test
    fun unreadableVariantsDecodeToNothing() {
        assertEquals(emptyList<String>(), VoiceCorrectionDb.decodeVariants("not json"))
    }
}
