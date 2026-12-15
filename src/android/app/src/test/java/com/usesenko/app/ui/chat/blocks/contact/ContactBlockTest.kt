package com.usesenko.app.ui.chat.blocks.contact

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/contact/fixtures (iOS: ContactBlockTests). */
class ContactBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/contact/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = ContactBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("kind"), b.kind.wire)
            assertEquals(name, e.getString("name"), b.name)
            assertEquals(name, e.str("subtitle"), b.subtitle)
            assertEquals(name, e.str("phone"), b.phone)
            assertEquals(name, e.str("email"), b.email)
            assertEquals(name, e.str("address"), b.address)
            assertEquals(name, e.str("hours"), b.hours)
            assertEquals(name, e.str("url"), b.url)
            assertEquals(name, e.str("dial"), b.dialUrl)
            assertEquals(name, e.str("mailto"), b.mailtoUrl)
            assertEquals(name, e.str("maps_android"), b.mapsUrl)
        }
    }

    @Test fun buttonsFollowContractOrder() {
        val b = ContactBlock.parse(fixture("cases.json").let { JSONObject(it).getJSONArray("cases").getJSONObject(0).getString("body") })!!
        assertEquals(
            listOf(ContactButton.CALL, ContactButton.EMAIL, ContactButton.DIRECTIONS, ContactButton.WEBSITE),
            ContactCardModel.buttons(b).map { it.first },
        )
        val nameOnly = ContactBlock.parse("""{"name":"N"}""")!!
        assertEquals(emptyList<Pair<ContactButton, String>>(), ContactCardModel.buttons(nameOnly))
        assertEquals(12 + 44, ContactCardModel.cardHeightDp(nameOnly))
    }

    @Test fun percentEncodingKeepsOnlyUnreserved() {
        assertEquals("a-._~%20%2F%3F%26%C3%A9%F0%9F%98%80", ContactBlock.percentEncode("a-._~ /?&é😀"))
    }

    @Test fun registered() {
        assertSame(ContactBlockRenderer, RichBlockRegistry.renderer("contact"))
    }
}
