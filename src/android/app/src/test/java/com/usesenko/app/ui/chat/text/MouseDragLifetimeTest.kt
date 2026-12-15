package com.usesenko.app.ui.chat.text

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import com.usesenko.app.ui.chat.SelectionController.DragIntent
import com.usesenko.app.ui.chat.SelectionController.Handle
import com.usesenko.app.ui.chat.text.SelectionGestures.MouseStep
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MouseDragLifetimeTest {

    private val slop = 8f
    private val intent = mutableStateOf<DragIntent?>(null)
    private var consumed = 0

    private fun step(travelled: Float, pressed: Boolean = true, at: Long = 1L) =
        MouseStep(Offset(travelled, 0f), pressed, travelled, at, Offset(travelled, 0f)) { consumed++ }

    private fun press(vararg steps: MouseStep?, begin: () -> Boolean = { true }): MouseStep? {
        val queue = ArrayDeque(steps.toList())
        return SelectionGestures.followMousePress(slop, intent, begin) { queue.removeFirst() }
    }

    @Test
    fun `a cancelled drag leaves no intent behind`() = runBlocking {
        val events = Channel<MouseStep?>(Channel.UNLIMITED)
        val published = MutableStateFlow(0)
        val gesture = async(Dispatchers.Default, start = CoroutineStart.UNDISPATCHED) {
            SelectionGestures.followMousePress(slop, intent, { true }) {
                published.value = consumed
                events.receive()
            }
        }
        events.send(step(20f))
        published.first { it == 1 }
        assertEquals(Offset(20f, 0f), intent.value?.point)
        gesture.cancelAndJoin()
        assertNull(intent.value)
    }

    @Test
    fun `a pointer that vanishes mid-drag leaves no intent behind`() {
        assertNull(press(step(20f), null))
        assertNull(intent.value)
    }

    @Test
    fun `a release ends the drag and is not a click`() {
        assertNull(press(step(20f), step(30f), step(30f, pressed = false)))
        assertNull(intent.value)
        assertEquals(2, consumed)
    }

    @Test
    fun `a release without a drag is the click`() {
        val click = press(step(1f), step(2f, pressed = false, at = 42L))
        assertNotNull(click)
        assertEquals(42L, click?.uptimeMs)
        assertEquals(0, consumed)
    }

    @Test
    fun `movement within slop selects nothing`() {
        var begun = false
        press(step(7.9f), step(0f, pressed = false), begin = { begun = true; true })
        assertEquals(false, begun)
    }

    @Test
    fun `a drag that starts off text publishes nothing`() {
        var seen = false
        assertNull(press(step(20f), begin = { seen = true; false }))
        assertTrue(seen)
        assertEquals(0, consumed)
    }

    @Test
    fun `a gesture that never dragged leaves another drag's intent alone`() {
        val handleDrag = DragIntent(Offset(5f, 5f), Handle.Start)
        intent.value = handleDrag
        press(step(1f), null)
        assertEquals(handleDrag, intent.value)
    }
}
