package com.usesenko.app.ui.chat.blocks

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Test

class LenientJsonTest {
    @Test fun dropsInvalidAndCaps() {
        val a = JSONArray("""["a", 1, null, "b", "c"]""")
        assertEquals(listOf("a", "b"), a.lenientList(2) { it as? String })
    }

    @Test fun nullArrayIsEmpty() {
        assertEquals(emptyList<String>(), (null as JSONArray?).lenientList(5) { it as? String })
    }

    @Test fun trimmedTruncatedTrimsAndRejectsEmpty() {
        assertEquals("ab", "  ab ".trimmedTruncated(5))
        assertEquals(null, "   ".trimmedTruncated(5))
        assertEquals("abc", "abcdef".trimmedTruncated(3))
    }

    @Test fun trimmedTruncatedNeverSplitsSurrogatePair() {
        val out = "😀".repeat(5).trimmedTruncated(3)!!
        assertEquals("😀".repeat(3), out)
        assertEquals(3, out.codePointCount(0, out.length))
        assertEquals("a😀", "a😀b".trimmedTruncated(2))
    }
}
