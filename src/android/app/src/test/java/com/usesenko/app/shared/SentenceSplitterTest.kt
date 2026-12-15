package com.usesenko.app.shared

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SentenceSplitterTest {
    @Test
    fun splitsKeepingTerminators() {
        val cases = listOf(
            "你好。今天天气不错！" to listOf("你好。", "今天天气不错！"),
            "没有标点的一句话" to listOf("没有标点的一句话"),
            "" to emptyList(),
            "   \n  " to emptyList(),
            "Hello. World!" to listOf("Hello.", "World!"),
            "甲；乙…" to listOf("甲；", "乙…"),
            "完整句。残句" to listOf("完整句。", "残句"),
            "  甲。   乙。  " to listOf("甲。", "乙。"),
            "甲\n乙" to listOf("甲\n乙"),
        )
        cases.forEach { (input, expected) -> assertEquals("input <$input>", expected, SentenceSplitter.split(input)) }
    }

    @Test
    fun terminatorSetFacts() {
        assertFalse(SentenceSplitter.TERMINATORS.contains('\n'))
        assertTrue(SentenceSplitter.TERMINATORS.contains('；'))
        assertTrue(SentenceSplitter.isTerminator('；'))
    }
}
