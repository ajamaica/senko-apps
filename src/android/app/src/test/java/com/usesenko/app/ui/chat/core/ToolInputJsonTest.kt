package com.usesenko.app.ui.chat.core

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ToolInputJsonTest {

    @Test
    fun `quoted text parses back to itself`() {
        val samples = listOf("", "plain", "q\"uote", "back\\slash", "line\nbreak\r\ttab", "\u0000\u0007\u001f", "emoji 🙂 / é")
        for (s in samples) {
            val quoted = ToolInputJson.quote(s)
            assertEquals(s, JSONObject("{\"v\":$quoted}").getString("v"))
        }
        assertEquals("\"\\u0007\"", ToolInputJson.quote("\u0007"))
    }

    @Test
    fun `partial strings`() {
        assertEquals("abc", ToolInputJson.partialString("p", "{\"p\": \"abc\"}"))
        assertEquals("ab", ToolInputJson.partialString("p", "{\"p\":\"ab"))
        assertNull(ToolInputJson.partialString("p", "{\"q\":\"ab\"}"))
        assertNull(ToolInputJson.partialString("p", "{\"p\": 3}"))
        assertEquals("a\"b", ToolInputJson.partialString("p", "{\"p\":\"a\\\"b\"}"))
    }

    @Test
    fun `params keep types and map json null to null`() {
        val m = ToolInputJson.params("{\"n\":2,\"b\":true,\"s\":\"x\",\"z\":null,\"o\":{\"k\":1}}")
        assertEquals(2, m["n"])
        assertEquals(true, m["b"])
        assertEquals("x", m["s"])
        assertTrue(m.containsKey("z"))
        assertNull(m["z"])
        assertTrue(m["o"] is JSONObject)
        assertTrue(ToolInputJson.params("").isEmpty())
        assertTrue(ToolInputJson.params("nope").isEmpty())
    }
}
