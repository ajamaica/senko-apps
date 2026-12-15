package com.usesenko.app.ui.chat

import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatViewModelUiStateExtTest {
    private val attachments = MutableStateFlow<List<InputAttachment>>(emptyList())
    private val toolDetail = MutableStateFlow<String?>(null)
    private val browser = MutableStateFlow(false)
    private val memory = MutableStateFlow(false)

    // The browser pool stays unset here, so any use of it fails the test.
    private val vm = ChatVmHarness.allocate(ChatViewModel::class.java).also {
        ChatVmHarness.set(it, "_attachments", attachments)
        ChatVmHarness.set(it, "_selectedToolDetailId", toolDetail)
        ChatVmHarness.set(it, "_showBrowserSheet", browser)
        ChatVmHarness.set(it, "_showMemorySheet", memory)
    }

    @Test fun `the tool detail opens and closes`() {
        vm.openToolDetail("block")
        assertEquals("block", toolDetail.value)
        vm.closeToolDetail()
        assertNull(toolDetail.value)
    }

    @Test fun `hiding the browser never builds the pool`() {
        browser.value = true
        vm.dismissBrowserSheet()
        assertFalse(browser.value)
        browser.value = true
        vm.toggleBrowserSheet()
        assertFalse(browser.value)
    }

    @Test fun `the memory sheet flips and dismisses`() {
        vm.toggleMemorySheet()
        assertTrue(memory.value)
        vm.toggleMemorySheet()
        assertFalse(memory.value)
        memory.value = true
        vm.dismissMemorySheet()
        assertFalse(memory.value)
    }

    @Test fun `attachments are added, removed by id and cleared`() {
        val first = attachment("1")
        val second = attachment("2")
        vm.addAttachment(first)
        vm.addAttachment(second)
        assertEquals(listOf(first, second), attachments.value)
        vm.removeAttachment("1")
        assertEquals(listOf(second), attachments.value)
        vm.clearAttachments()
        assertTrue(attachments.value.isEmpty())
    }

    @Test fun `concurrent adds lose nothing`() {
        val threads = (0 until 8).map { thread ->
            Thread { repeat(500) { vm.addAttachment(attachment("$thread-$it")) } }
        }
        threads.forEach(Thread::start)
        threads.forEach(Thread::join)
        assertEquals(4_000, attachments.value.map { it.id }.toSet().size)
    }

    private fun attachment(id: String) =
        ChatVmHarness.allocate(InputAttachment::class.java).also { ChatVmHarness.set(it, "id", id) }
}
