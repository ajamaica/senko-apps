package com.usesenko.app.provider.local

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Resolves every reflected LiteRT-LM member against the pinned library. An
 * instrumented test because the library's classes target Java 21, which the
 * JDK 17 unit-test JVM cannot load; ART can.
 */
class LiteRtLmApiTest {
    @Test
    fun everyMemberResolves() {
        // Touching the object resolves all of its members; a renamed or
        // re-typed one throws here instead of on a phone.
        assertNotNull(LiteRtLmApi.sendMessageAsync)
        assertNotNull(LiteRtLmApi.newConversationConfig)
        assertTrue(LiteRtLmApi.isText(LiteRtLmApi.construct(LiteRtLmApi.newText, "hi")))
    }

    @Test
    fun historyBecomesLibraryMessages() {
        val text = LiteRtLmApi.contentsOf("hello")
        assertEquals(1, (LiteRtLmApi.call(LiteRtLmApi.contentsList, text) as List<*>).size)
        val call = LiteRtLmApi.construct(LiteRtLmApi.newToolCall, "shell_execute", mapOf("command" to "ls"))
        val model = LiteRtLmApi.model(text, listOf(call))
        assertEquals(listOf(call), LiteRtLmApi.call(LiteRtLmApi.toolCalls, model))
    }

    @Test
    fun proxiesAnswerObjectMethods() {
        val proxy = LiteRtLmApi.implement(LiteRtLmApi.openApiTool) { _, _ -> "{}" }
        assertTrue(proxy == proxy)
        assertSame(LiteRtLmApi.openApiTool, proxy.javaClass.interfaces.single())
    }
}
