package com.usesenko.app.provider

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/** The text is the one Android's `JSONObject.toString()` gives; these are that writer's rules, spelled out. */
class JsonBytesTest {
    private fun text(value: JSONObject) = JsonBytes.of(value).utf8()

    @Test fun `quotes backslashes and slashes go behind a backslash`() {
        assertEquals("""{"k":"a\"b\\c\/d"}""", text(JSONObject().put("k", "a\"b\\c/d")))
    }

    @Test fun `control characters are written by name or by number`() {
        assertEquals("""{"k":"\t\b\n\r\f\u0000\u001f "}""", text(JSONObject().put("k", "\t\b\n\r\u000c\u0000\u001f ")))
    }

    @Test fun `text outside ASCII is written as itself in UTF-8`() {
        val value = JSONObject().put("k", "día 日本 😀 \u007f\u2028")
        assertEquals("{\"k\":\"día 日本 😀 \u007f\u2028\"}", text(value))
        assertEquals("día 日本 😀 \u007f\u2028", JSONObject(text(value)).getString("k"))
    }

    @Test fun `a name is quoted as a string is`() {
        assertEquals("""{"a\/b\n":true}""", text(JSONObject().put("a/b\n", true)))
    }

    @Test fun `numbers booleans null and nesting`() {
        val array = JSONArray().put(1).put(2.5).put(3.0).put(-0.0).put(10_000_000_000L).put(false).put(JSONObject.NULL)
            .put(JSONObject()).put(JSONArray()).put(JSONObject().put("in", JSONArray().put("x")))
        assertEquals("""{"list":[1,2.5,3,-0,10000000000,false,null,{},[],{"in":["x"]}]}""", text(JSONObject().put("list", array)))
    }

    @Test fun `any other value is its text quoted`() {
        assertEquals("""{"k":"a\/b"}""", text(JSONObject().put("k", StringBuilder("a/b"))))
    }

    @Test fun `a long text with one character to quote keeps everything around it`() {
        val long = "x".repeat(70_000) + "\"" + "y".repeat(70_000)
        val written = text(JSONObject().put("k", long))
        assertEquals("{\"k\":\"\"}".length + long.length + 1, written.length)
        assertEquals(long, JSONObject(written).getString("k"))
    }

    @Test fun `what is written reads back as the same value`() {
        val value = JSONObject().put("model", "m").put("stream", true).put("max_tokens", 8192).put("temperature", 0.7)
            .put("messages", JSONArray().put(JSONObject().put("role", "user").put("content", "line one\nline \"two\" </script> \\ end")))
        assertEquals(value.toString(), JSONObject(text(value)).toString())
    }
}
