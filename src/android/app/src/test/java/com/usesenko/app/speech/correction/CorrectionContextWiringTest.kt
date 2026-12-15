package com.usesenko.app.speech.correction

import com.usesenko.app.speech.correction.CorrectionSourceMessage.Role
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CorrectionContextWiringTest {
    private fun message(role: String, content: String, vararg blocks: AssistantBlock) =
        ChatMessage(id = "m", role = role, content = content, toolBlocks = blocks.toList())

    private fun block(kind: String, content: String) = AssistantBlock(id = "b", kind = kind, content = content)

    private fun convert(vararg messages: ChatMessage) = VoiceCorrection.toSourceMessages(messages.toList())

    @Test
    fun onlyUserAndAssistantTurnsAreKept() {
        val result = convert(
            message("user", "带我去石塘"),
            message("system", "Compacted 3 messages"),
            message("assistant", "好的"),
        )
        assertEquals(listOf(Role.USER, Role.ASSISTANT), result.map { it.role })
        assertTrue(result.none { it.text.contains("Compacted") })
    }

    @Test
    fun assistantTextBlocksWinOverThinkingAndTools() {
        val result = convert(
            message(
                "assistant", "关于食堂的对话",
                block("thinking", "让我想想…"),
                block("text", "食堂在二号楼。"),
                block("tool_use", "shell_execute ls"),
            ),
        )
        assertEquals(listOf("食堂在二号楼。"), result.map { it.text })
    }

    @Test
    fun assistantWithoutTextBlocksFallsBackToContent() {
        val result = convert(message("assistant", "直接回答", block("tool_use", "curl x")))
        assertEquals(listOf("直接回答"), result.map { it.text })
    }

    @Test
    fun attachmentMarkupIsStripped() {
        val result = convert(message("user", "看这个 <user-attached-files>report.pdf</user-attached-files> 文件"))
        assertEquals(1, result.size)
        val text = result.single().text
        assertFalse(text.contains("user-attached-files"))
        assertTrue(text.contains("看这个"))
        assertTrue(text.contains("文件"))
    }

    @Test
    fun blankTurnsAreDropped() {
        assertTrue(convert(message("user", "   "), message("assistant", "", block("text", "  "))).isEmpty())
    }

    @Test
    fun plainUserTextPassesThrough() {
        assertEquals(listOf("明天中午在食堂吃饭"), convert(message("user", "明天中午在食堂吃饭")).map { it.text })
    }
}
