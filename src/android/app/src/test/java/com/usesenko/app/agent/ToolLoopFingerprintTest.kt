package com.usesenko.app.agent

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ToolLoopFingerprintTest {
    @Test fun `nested containers have a stable known fingerprint`() {
        val expected = "a75549c138bd611d19a4b615956c7839b102426950b555e08270a2f8f3c3ea0a"
        val values = listOf(
            linkedMapOf("b" to listOf(1, null, mapOf("x" to "hi")), "a" to true),
            mapOf("a" to true, "b" to arrayOf(1, null, JSONObject("""{"x":"hi"}"""))),
            mapOf("b" to JSONArray("""[1,null,{"x":"hi"}]"""), "a" to true),
        )
        values.forEach { assertEquals(expected, ToolLoopFingerprint.arguments("read", it)) }
    }

    @Test fun `only top level title is omitted`() {
        assertEquals(
            "d9ad0dcdcfe986969530275521c4d850b617825b7810bd422e19046bae430bef",
            ToolLoopFingerprint.arguments("read", mapOf("tool_title" to "ignore", "nested" to mapOf("tool_title" to "keep"))),
        )
        assertNotEquals(ToolLoopFingerprint.arguments("a", emptyMap()), ToolLoopFingerprint.arguments("b", emptyMap()))
    }

    @Test fun `json null sentinel keeps its container dependent encoding`() {
        assertEquals(
            "2f9bf28b422707c0376ee191a2f59b1fd5ad381f20d0c0ef420cd9b8fdcfd1b7",
            ToolLoopFingerprint.arguments("read", mapOf("direct" to JSONObject.NULL, "wrapped" to JSONArray("[null]"))),
        )
    }

    @Test fun `unsupported values and nonfinite numbers retain Android encoding`() {
        val custom = object { override fun toString() = "custom" }
        assertEquals(
            "c2cc130848fd0cd24c0501892f2ec1022d0d74a66e0ded1a341d0ee9793b0691",
            ToolLoopFingerprint.arguments("read", mapOf("fallback" to custom, "n" to Double.NaN)),
        )
    }

    @Test fun `both error and output contribute without normalization`() {
        assertEquals("05d380fe5c924d7f3bcc9d818e5db0626e34f65908f6ff61fe434020f6852485", ToolLoopFingerprint.outcome(null, null))
        assertEquals(ToolLoopFingerprint.outcome(null, null), ToolLoopFingerprint.outcome("", ""))
        val first = ToolLoopFingerprint.outcome("ready", "failed")
        assertNotEquals(first, ToolLoopFingerprint.outcome("changed", "failed"))
        assertNotEquals(first, ToolLoopFingerprint.outcome("ready", "different"))
        assertNotEquals(first, ToolLoopFingerprint.outcome(" ready ", "failed"))
        assertNotEquals(ToolLoopFingerprint.outcome("took 1ms", null), ToolLoopFingerprint.outcome("took 2ms", null))
    }

    @Test fun `missing tool matching preserves spelling and pattern priority`() {
        assertEquals("Foo.bar-2", ToolLoopFingerprint.unknownTool("⚠ UNKNOWN TOOL: 'Foo.bar-2'"))
        assertEquals("second", ToolLoopFingerprint.unknownTool("tool first not found; unknown tool: second"))
        assertEquals("Foo_2", ToolLoopFingerprint.unknownTool("tool \"Foo_2\" IS NOT AVAILABLE"))
        assertNull(ToolLoopFingerprint.unknownTool(null))
        assertNull(ToolLoopFingerprint.unknownTool(" \n "))
        assertNull(ToolLoopFingerprint.unknownTool("tool is working"))
    }

    @Test fun `escaping unicode and large output retain all bytes`() {
        val text = "a\"b\\c\n🙂\u0001".repeat(20_000)
        val output = ToolLoopFingerprint.outcome(text, "error")
        val expected = java.security.MessageDigest.getInstance("SHA-256")
            .digest("err=error\u0001out=$text".toByteArray()).joinToString("") { "%02x".format(it) }
        assertEquals(expected, output)
        assertNotEquals(ToolLoopFingerprint.arguments("read", mapOf("x" to text)), ToolLoopFingerprint.arguments("read", mapOf("x" to text.dropLast(1))))
    }
}
