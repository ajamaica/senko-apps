package com.usesenko.app.ui.chat

import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Test

/** The empty chat hint takes the largest shape the room above the composer allows. */
class ChatEmptyHintShapeTest {

    private fun fitting(room: Int, fontScale: Float = 1f) = ChatEmptyHintShape.fitting(room.dp, fontScale)

    @Test
    fun `an open screen shows the mark, the title and the line`() {
        assertEquals(ChatEmptyHintShape.FULL, fitting(480))
        assertEquals(ChatEmptyHintShape.FULL, fitting(156))
    }

    @Test
    fun `the keyboard leaves a smaller shape rather than nothing`() {
        assertEquals(ChatEmptyHintShape.MARK_AND_TITLE, fitting(155))
        assertEquals(ChatEmptyHintShape.MARK_AND_TITLE, fitting(98))
        assertEquals(ChatEmptyHintShape.TITLE, fitting(97))
        assertEquals(ChatEmptyHintShape.TITLE, fitting(56))
    }

    @Test
    fun `no room for the title shows nothing`() {
        assertEquals(ChatEmptyHintShape.NONE, fitting(55))
        assertEquals(ChatEmptyHintShape.NONE, fitting(0))
    }

    @Test
    fun `larger text needs more room for the same shape`() {
        assertEquals(ChatEmptyHintShape.FULL, fitting(200))
        assertEquals(ChatEmptyHintShape.MARK_AND_TITLE, fitting(200, fontScale = 2f))
        assertEquals(ChatEmptyHintShape.TITLE, fitting(100, fontScale = 2f))
    }

    @Test
    fun `smaller text never shrinks the room a shape needs`() {
        assertEquals(fitting(155), fitting(155, fontScale = 0.85f))
    }
}
