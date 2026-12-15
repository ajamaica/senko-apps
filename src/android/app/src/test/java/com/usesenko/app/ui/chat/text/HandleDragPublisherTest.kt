package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import com.usesenko.app.ui.chat.SelectionController
import com.usesenko.app.ui.chat.SelectionController.DragIntent
import com.usesenko.app.ui.chat.SelectionController.Handle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class HandleDragPublisherTest {

    private val intent = SelectionController().dragIntent
    private val popup = HandleDragPublisher(intent, Handle.End)

    @Test
    fun `a drag is the anchor plus the deltas since`() {
        popup.start(Offset(10f, 20f))
        popup.moveBy(Offset(1f, 2f))
        popup.moveBy(Offset(3f, 4f))
        assertEquals(DragIntent(Offset(14f, 26f), Handle.End), intent.value)
    }

    @Test
    fun `the popup's own release clears its drag`() {
        popup.start(Offset(10f, 20f))
        popup.release()
        assertNull(intent.value)
    }

    @Test
    fun `an idle popup leaving composition keeps a mouse drag alive`() {
        val mouse = DragIntent(Offset(5f, 900f), Handle.End)
        intent.value = mouse
        popup.release()
        assertSame(mouse, intent.value)
    }

    @Test
    fun `a popup whose drag was taken over neither clears nor moves the new one`() {
        popup.start(Offset(10f, 20f))
        val mouse = DragIntent(Offset(10f, 20f), Handle.End)
        intent.value = mouse
        popup.moveBy(Offset(1f, 1f))
        popup.release()
        assertSame(mouse, intent.value)
    }

    @Test
    fun `a second release does nothing`() {
        popup.start(Offset(10f, 20f))
        popup.release()
        val mouse = DragIntent(Offset(5f, 900f), Handle.End)
        intent.value = mouse
        popup.release()
        assertSame(mouse, intent.value)
    }
}
