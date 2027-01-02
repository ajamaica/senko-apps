package com.usesenko.app.provider

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** On a device: the bytes are the UTF-8 of the text the system's own `JSONObject.toString()` gives. */
@RunWith(AndroidJUnit4::class)
class JsonBytesDeviceTest {
    private fun same(value: JSONObject) =
        assertEquals(value.toString().toByteArray(Charsets.UTF_8).toList(), JsonBytes.of(value).toByteArray().toList())

    @Test fun everyCharacterIsQuotedAsTheSystemQuotesIt() {
        val all = StringBuilder()
        for (code in 0..0xFFFF) if (code !in 0xD800..0xDFFF) all.append(code.toChar())
        all.append("😀").append("\uD83D").append("tail")
        same(JSONObject().put("text", all.toString()).put(all.substring(0, 200), 1))
    }

    @Test fun numbersAndNestingAreWrittenAsTheSystemWritesThem() {
        val numbers = JSONArray().put(0).put(-1).put(1.0).put(-0.0).put(2.5).put(1e21).put(1e-7).put(Long.MAX_VALUE).put(Int.MIN_VALUE)
            .put(3.0f).put(0.1f).put(true).put(false).put(JSONObject.NULL).put(java.math.BigDecimal("12.50")).put(java.math.BigInteger.TEN)
        val value = JSONObject().put("model", "m").put("stream", true).put("numbers", numbers).put("empty", JSONObject()).put("none", JSONArray())
            .put("other", StringBuilder("a/b")).put("messages", JSONArray().put(JSONObject().put("role", "user").put("content",
                JSONArray().put(JSONObject().put("type", "text").put("text", "line one\nline \"two\" </script> \\ end\u0000\u001f")))))
        same(value)
    }
}
