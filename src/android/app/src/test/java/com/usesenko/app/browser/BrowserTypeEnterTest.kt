package com.usesenko.app.browser

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** browser_use type's Enter convention (ruling R11) on the JVM; BrowserFormScriptTest runs it in a real WebView. */
class BrowserTypeEnterTest {
    @Test fun lineBreakAtTheEndPressesEnter() {
        for (text in listOf("hi\n", "hi\r", "hi\r\n")) {
            val script = BrowserUseJS.type("#a", text)
            assertTrue(text, script.contains("var value = 'hi';"))
            assertTrue(text, script.contains("var submitted = pressEnter(target);"))
            assertTrue(text, script.contains("pressedEnter: true, submitted: submitted"))
        }
        val plain = BrowserUseJS.type("#a", "hi")
        assertFalse(plain.contains("pressEnter"))
        assertTrue(plain.contains("var value = 'hi';"))
        assertEquals(BrowserUseJS.type("#a", "a\nb"), BrowserUseJS.type("#a", "a\nb").also { assertFalse(it.contains("pressEnter")) })
    }

    @Test fun submitIntentParses() {
        assertEquals(BrowserSubmitIntent(true, false, "Send"), BrowserSubmitIntent.parse("{\"submits\":true,\"sensitive\":false,\"label\":\"Send\"}"))
        assertEquals(BrowserSubmitIntent(false, true, null), BrowserSubmitIntent.parse("{\"submits\":false,\"sensitive\":true,\"label\":null}"))
        assertEquals(null, BrowserSubmitIntent.parse("nope"))
    }
}
