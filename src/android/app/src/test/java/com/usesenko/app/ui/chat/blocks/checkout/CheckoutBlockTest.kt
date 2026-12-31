package com.usesenko.app.ui.chat.blocks.checkout

import com.usesenko.app.peoplechat.PeopleChatSenko
import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/checkout/fixtures (iOS: CheckoutBlockTests). */
class CheckoutBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/checkout/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        assertTrue(cases.length() > 0)
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = CheckoutBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("url"), b.url)
            assertEquals(name, e.getString("host"), b.host)
            assertEquals(name, e.text("title"), b.title)
            assertEquals(name, e.text("currency"), b.currency)
            assertEquals(name, e.getInt("decimals"), b.decimals)
            val items = e.getJSONArray("items")
            assertEquals(
                name,
                (0 until items.length()).map { k -> items.getJSONArray(k).let { listOf(it.getString(0), it.getLong(1), it.getLong(2), it.getLong(3)) } },
                b.items.map { listOf(it.name, it.qtyMilli, it.priceMinor, it.line) },
            )
            assertEquals(name, if (e.isNull("total_minor")) null else e.getLong("total_minor"), b.totalMinor)
            assertEquals(name, e.text("note"), b.note)
        }
    }

    /** The byte limit counts the whole body: exactly 4096 is accepted, one more is not. */
    @Test fun byteLimit() {
        val body = """{"url":"https://a.example/c"}"""
        assertEquals("https://a.example/c", CheckoutBlock.parse(body.padEnd(CheckoutBlock.MAX_BYTES))?.url)
        assertNull(CheckoutBlock.parse(body.padEnd(CheckoutBlock.MAX_BYTES + 1)))
    }

    @Test fun registered() {
        assertSame(CheckoutBlockRenderer, RichBlockRegistry.renderer("CHECKOUT"))
    }

    @Test fun notInGroupChat() {
        assertFalse("checkout" in PeopleChatSenko.CARD_LANGUAGES)
    }
}
