package com.usesenko.app.ui.peoplechat

import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import com.usesenko.app.R
import com.usesenko.app.peoplechat.PeopleChat
import com.usesenko.app.peoplechat.PeopleChatActivity
import com.usesenko.app.peoplechat.PeopleChatException
import com.usesenko.app.peoplechat.PeopleChatMember
import com.usesenko.app.peoplechat.PeopleChatMessage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PeopleChatTextTest {
    private fun chat(id: String, at: Long, title: String? = id) = PeopleChat(
        id, title, "m1", at,
        listOf(PeopleChatMember("m1", "Maple Whiskers", "sage-ginger", true), PeopleChatMember("m2", "Juniper Paws", "lilac-grey")),
        lastMessage = PeopleChatMessage("x", 1, "text", "m2", "See you at the lake", at),
    )

    @Test fun `a link's life is whole hours then whole minutes and never under a minute`() {
        assertEquals(true to 24, PeopleChatText.linkLifeParts(86_400))
        assertEquals(true to 21, PeopleChatText.linkLifeParts(77_400))
        assertEquals(true to 1, PeopleChatText.linkLifeParts(3_600))
        assertEquals(false to 59, PeopleChatText.linkLifeParts(3_599))
        assertEquals(false to 1, PeopleChatText.linkLifeParts(5))
        assertEquals(false to 1, PeopleChatText.linkLifeParts(-10))
    }

    @Test fun `refusals map to their own words and anything else to unreachable`() {
        assertEquals(R.string.people_chat_error_chat_full, PeopleChatText.error(PeopleChatException("chat_full", 409)))
        assertEquals(R.string.people_chat_error_gone, PeopleChatText.error(PeopleChatException("member_not_found", 404)))
        assertEquals(R.string.people_chat_error_unreachable, PeopleChatText.error(PeopleChatException("brand_new_code", 400)))
        assertEquals(R.string.people_chat_error_unreachable, PeopleChatText.error(IllegalStateException()))
    }

    @Test fun `search looks at the title the people and the last message`() {
        val trip = chat("Weekend trip", 1)
        assertTrue(PeopleChatText.matches(trip, "  "))
        assertTrue(PeopleChatText.matches(trip, "weekend"))
        assertTrue(PeopleChatText.matches(trip, "JUNIPER"))
        assertTrue(PeopleChatText.matches(trip, "lake"))
        assertFalse(PeopleChatText.matches(trip, "dessert"))
    }

    @Test fun `only text from one person in a row is a run`() {
        val first = PeopleChatMessage("1", 1, "text", "m2", "a")
        assertTrue(PeopleChatText.sameRun(first, first.copy(id = "2", seq = 2)))
        assertFalse(PeopleChatText.sameRun(first, first.copy(sender = "m1")))
        assertFalse(PeopleChatText.sameRun(first, first.copy(kind = "senko")))
        assertFalse(PeopleChatText.sameRun(first.copy(kind = "event", sender = null), first))
    }

    @Test fun `the activity line names one person or says several`() {
        val trip = chat("t", 1)
        assertNull(PeopleChatText.doing(emptyMap(), trip))
        assertNull(PeopleChatText.doing(mapOf("m2" to PeopleChatActivity.Typing), null))
        assertEquals(PeopleChatText.Doing.Typing("Juniper Paws"), PeopleChatText.doing(mapOf("m2" to PeopleChatActivity.Typing, "gone" to PeopleChatActivity.Typing), trip))
        assertEquals(PeopleChatText.Doing.SeveralTyping, PeopleChatText.doing(mapOf("m1" to PeopleChatActivity.Typing, "m2" to PeopleChatActivity.Typing), trip))
        assertEquals(PeopleChatText.Doing.SenkoWorking("Maple Whiskers"),
            PeopleChatText.doing(mapOf("m1" to PeopleChatActivity.Senko, "m2" to PeopleChatActivity.Typing), trip))
    }

    @Test fun `a Senko answer keeps bold code and list dots and leaves links and pictures as written`() {
        val answer = PeopleChatText.answer("**Lake trail** is `7.4 km`.\n- Start early\n  * Bring water\n![x](https://evil.example/a.png) [site](https://a.example) 2 ** 3")
        assertEquals("Lake trail is 7.4 km.\n•  Start early\n•  Bring water\n![x](https://evil.example/a.png) [site](https://a.example) 2 ** 3", answer.text)
        assertEquals(FontWeight.SemiBold, answer.spanStyles.single { it.start == 0 }.item.fontWeight)
        assertEquals(FontFamily.Monospace, answer.spanStyles.single { it.item.fontFamily != null }.item.fontFamily)
        // Nothing to tap and nothing to load.
        assertTrue(answer.getStringAnnotations(0, answer.length).isEmpty())
        assertEquals("**", PeopleChatText.answer("**").text)
        assertEquals("a ` b", PeopleChatText.answer("a ` b").text)
    }

    @Test fun `History keeps pinned chats first and mixes group chats in by date`() {
        data class Own(val id: String, val at: Long, val pinned: Boolean = false)
        val own = listOf(Own("pin", 10, pinned = true), Own("new", 400), Own("old", 100))
        val groups = listOf(chat("g-mid", 200), chat("g-top", 500), chat("g-last", 50))
        val merged = PeopleChatHistoryEntry.merged(own, groups, { it.id }, { it.pinned }, { it.at })
        assertEquals(listOf("pin", "people-chat-g-top", "new", "people-chat-g-mid", "old", "people-chat-g-last"), merged.map { it.key })
        assertEquals(listOf("people-chat-g-top"), PeopleChatHistoryEntry.merged(emptyList<Own>(), groups.subList(1, 2), { it.id }, { it.pinned }, { it.at }).map { it.key })
        assertEquals(3, PeopleChatHistoryEntry.merged(own, emptyList(), { it.id }, { it.pinned }, { it.at }).size)
    }
}
