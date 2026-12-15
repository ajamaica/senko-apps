package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Where a long streaming reply may be split for incremental parsing: after a line break, outside the
 * live tail, with no bold / strike / link span left open. Code spans are literal text.
 */
class SafeInlineSplitOffsetTest {

    private val sentence = "这是一段用于填充长度的普通中文句子，没有任何标记符号。"

    /** [lines] numbered lines of plain prose, each ending in a line break. */
    private fun padding(lines: Int = 90) = (1..lines).joinToString("") { "$it. $sentence\n" }

    /** A tail longer than the live window, with no line break in it. */
    private val tail = "z".repeat(300)

    private fun offset(text: String) = safeInlineSplitOffset(text)

    @Test
    fun `bold marks inside a closed code span do not block a split`() {
        assertTrue(offset("1. 通配符写法 `a**b` 注意\n" + padding() + tail) > 0)
    }

    @Test
    fun `the split point never moves back as the reply grows`() {
        val head = "1. 通配符 `x**y` 说明\n" + padding()
        val short = offset(head + tail)
        val long = offset(head + padding(40) + tail)
        assertTrue(short > 0)
        assertTrue("short $short, long $long", long >= short)
    }

    @Test
    fun `a lone backtick is literal and a balanced bold pair after it closes`() {
        assertTrue(offset("1. 孤立反引号 ` 后面还有 **加粗** 内容\n" + padding() + tail) > 0)
    }

    @Test
    fun `bold that is still open allows no split`() {
        assertEquals(0, offset("1. 开头 **还没有闭合\n" + padding() + tail))
    }

    @Test
    fun `the split lands just after a line break`() {
        val text = "1. 代码 `a**b` 与 **加粗** 混排\n" + padding() + tail
        val at = offset(text)
        assertTrue(at > 0)
        assertEquals('\n', text[at - 1])
    }

    @Test
    fun `short text is never split`() {
        assertEquals(0, offset("1. 很短的内容\n"))
    }
}
