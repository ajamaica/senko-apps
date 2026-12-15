package com.usesenko.app.shared

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * [TextSegmenter] on a real device: Chinese goes through the bundled dictionary, other scripts through the
 * platform word breaker; tokens always join back to the input, and search mode adds sub-words.
 */
@RunWith(AndroidJUnit4::class)
class TextSegmenterTest {
    private val segmenter = TextSegmenter.getInstance(InstrumentationRegistry.getInstrumentation().targetContext)

    private fun assertLossless(text: String, tokens: List<String>) {
        assertTrue(text, tokens.isNotEmpty())
        assertEquals(text, tokens.joinToString(""))
    }

    // Chinese

    @Test
    fun latinRunInsideChineseStaysWhole() {
        val text = "苹果iPhone手机很好用"
        val tokens = segmenter.segment(text)
        assertLossless(text, tokens)
        assertTrue(tokens.toString(), "iPhone" in tokens)
    }

    @Test
    fun acronymsInsideChineseStayWhole() {
        val text = "这个API接口返回JSON格式数据"
        val tokens = segmenter.segment(text)
        assertLossless(text, tokens)
        assertTrue(tokens.toString(), "API" in tokens && "JSON" in tokens)
    }

    @Test
    fun ambiguousSentencesSplitTheExpectedWay() {
        mapOf(
            "结婚的和尚未结婚的" to listOf("结婚", "的", "和", "尚未", "结婚", "的"),
            "乒乓球拍卖完了" to listOf("乒乓球", "拍卖", "完", "了"),
            "南京市长江大桥" to listOf("南京市", "长江大桥"),
        ).forEach { (text, expected) -> assertEquals(text, expected, segmenter.segment(text)) }
    }

    @Test
    fun properNounsAreKept() {
        val text = "马云在杭州创办了阿里巴巴集团"
        val tokens = segmenter.segment(text)
        assertLossless(text, tokens)
        listOf("马云", "杭州", "阿里巴巴").forEach { assertTrue("missing $it in $tokens", it in tokens) }
    }

    @Test
    fun longCompoundIsLossless() {
        val text = "中国科学院计算技术研究所"
        assertLossless(text, segmenter.segment(text))
    }

    // Other languages

    @Test
    fun englishSplitsOnWords() {
        mapOf(
            "Hello world how are you" to listOf("Hello", "world", "how", "are", "you"),
            "The quick brown fox jumps" to listOf("The", "quick", "brown", "fox", "jumps"),
            "A" to listOf("A"),
        ).forEach { (text, expected) -> assertEquals(text, expected, segmenter.segment(text)) }
    }

    @Test
    fun mostlyLatinMixedTextKeepsTheBrand() {
        val tokens = segmenter.segment("他在Google工作了3年")
        assertTrue(tokens.isNotEmpty())
        assertTrue(tokens.toString(), "Google" in tokens)
    }

    @Test
    fun japaneseIsSegmented() {
        assertTrue(segmenter.segment("これはとてもおいしいラーメンでしたね").isNotEmpty())
    }

    @Test
    fun kanjiHeavyJapaneseAvoidsTheChineseDictionary() {
        val tokens = segmenter.segment("東京は日本の首都です")
        assertTrue(tokens.isNotEmpty())
        assertTrue(tokens.toString(), tokens.any { it.contains("東京") })
    }

    // Empty input

    @Test
    fun blankInputHasNoTokens() {
        assertTrue(segmenter.segment("").isEmpty())
        assertTrue(segmenter.segment("   ").isEmpty())
        assertTrue(segmenter.segmentForSearch("").isEmpty())
    }

    // Search mode

    @Test
    fun searchModeAddsSubwords() {
        val text = "中国科学院计算技术研究所"
        val search = segmenter.segmentForSearch(text)
        assertTrue(search.isNotEmpty())
        assertTrue(search.size >= segmenter.segment(text).size)
    }

    // Performance

    /**
     * Guards against a pathological slowdown, not machine speed: a phone segments this in well
     * under a second, and 5 s leaves room for a slow emulator.
     */
    @Test
    fun tenThousandCharactersInReasonableTime() {
        val text = "这是一个用于测试分词性能的中文句子。".repeat(600)
        assertTrue(text.length >= 10_000)
        segmenter.segment("预热")
        val started = System.nanoTime()
        val tokens = segmenter.segment(text)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000
        assertTrue(tokens.isNotEmpty())
        assertTrue("took ${elapsedMs}ms", elapsedMs < 5_000)
    }
}
