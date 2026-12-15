package com.usesenko.app.shared

import org.junit.Assert.assertEquals
import org.junit.Test

class TextSegmenterLanguageDetectionTest {
    private fun expect(expected: Boolean, vararg inputs: String) = inputs.forEach { input ->
        assertEquals("input <$input>", expected, TextSegmenter.isMajorityChinese(input))
    }

    @Test
    fun hanHeavyTextIsChinese() = expect(
        true,
        "苹果手机很好用",
        "马云在杭州创办了阿里巴巴集团",
        "中国科学院计算技术研究所",
        "苹果iPhone手机很好用",
        "这个API接口返回JSON格式数据",
        "好",
    )

    @Test
    fun latinTextIsNotChinese() = expect(false, "Hello world how are you", "The quick brown fox jumps", "A")

    @Test
    fun anyKanaMeansJapanese() = expect(
        false,
        "東京は日本の首都です",
        "これはとてもおいしいラーメンでしたね",
        "東京都の人口",
        "東京タワー",
    )

    @Test
    fun mixedTextBelowHalfHanIsNotChinese() = expect(false, "Meeting at 3pm in 会议室 with the whole team today")

    @Test
    fun blankTextIsNotChinese() = expect(false, "", "   ", "\n\t  ")

    @Test
    fun whitespaceIsNotCountedAndHalfIsEnough() = expect(true, "   苹  果   手  机   ", "中文ab")

    @Test
    fun onlyTheSampleWindowIsRead() {
        expect(true, "中".repeat(200) + "これはひらがな", "中".repeat(200) + "abcabc")
        expect(false, "a".repeat(200) + "中文中文中文")
    }
}
