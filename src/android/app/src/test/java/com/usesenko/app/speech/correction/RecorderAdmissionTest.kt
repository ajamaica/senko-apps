package com.usesenko.app.speech.correction

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RecorderAdmissionTest {
    /** Fixed pinyin keys; the real normalizer needs android.icu, absent on the JVM. */
    private val pinyin = object : PhoneticNormalizer {
        private val keys = mapOf(
            "张山" to "zhangshan",
            "张三" to "zhangsan",
            "石塘" to "shitang",
            "食堂" to "shitang",
            "吃饭" to "chifan",
            "看电影" to "kandianying",
        )
        override val locale = "zh"
        override fun normalize(text: String) = keys[text] ?: text.lowercase()
    }

    private fun admitted(from: String, to: String, sentenceLength: Int = 40) =
        CorrectionAdmission.judge(from, to, pinyin, sentenceLength).isAdmitted

    @Test
    fun homophoneFixIsAdmitted() {
        assertTrue(admitted("张山", "张三"))
    }

    @Test
    fun identicalSoundIsAdmitted() {
        assertTrue(admitted("石塘", "食堂"))
    }

    @Test
    fun unrelatedRewriteIsRejected() {
        assertFalse(admitted("吃饭", "看电影"))
    }

    @Test
    fun longEditCoveringMostOfTheSentenceIsRejected() {
        val verdict = CorrectionAdmission.judge("张山说今天有空了", "张三说明天有空了", pinyin, 9)
        assertTrue(verdict.toString(), verdict is CorrectionAdmission.Verdict.RejectedTooGlobal)
    }

    @Test
    fun longEditInsideALongerSentenceIsJudgedBySound() {
        val verdict = CorrectionAdmission.judge("张山说今天有空了", "张三说明天有空了", pinyin, 20)
        assertTrue(verdict.toString(), verdict is CorrectionAdmission.Verdict.Homophone)
    }

    @Test
    fun typedTermThatIsTheWholeTextIsAdmitted() {
        val verdict = CorrectionAdmission.judge("石塘", "食堂", pinyin, 2)
        assertEquals(CorrectionAdmission.Verdict.Homophone(1.0), verdict)
    }

    @Test
    fun unrelatedTermThatIsTheWholeTextIsAReword() {
        for (sentenceLength in listOf(2, 3)) {
            val verdict = CorrectionAdmission.judge("吃饭", "看电影", pinyin, sentenceLength)
            assertTrue(verdict.toString(), verdict is CorrectionAdmission.Verdict.RejectedReword)
        }
    }
}

class TypedVocabularyBuilderTest {
    @Test
    fun attachmentMarkupIsRemoved() {
        assertEquals(
            "看看这个怎么样",
            TypedVocabularyBuilder.stripAttachmentMarkup("看看这个<user-attached-files>photo.png</user-attached-files>怎么样"),
        )
    }

    @Test
    fun ordinaryTextIsTrimmed() {
        assertEquals("普通消息", TypedVocabularyBuilder.stripAttachmentMarkup("  普通消息  "))
    }

    @Test
    fun unclosedMarkupIsLeftAlone() {
        val text = "开头<user-attached-files>没有结束"
        assertEquals(text, TypedVocabularyBuilder.stripAttachmentMarkup(text))
    }
}
