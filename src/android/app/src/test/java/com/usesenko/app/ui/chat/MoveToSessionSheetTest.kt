package com.usesenko.app.ui.chat

import com.usesenko.app.data.db.ChatSessionEntity
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

class MoveToSessionSheetTest {
    private val day = 86_400_000L

    /** Sunday 2026-11-01, 12:00 UTC. */
    private val sunday = 1_793_534_400_000L

    private lateinit var zone: TimeZone
    private lateinit var locale: Locale

    @Before fun pin() {
        zone = TimeZone.getDefault()
        locale = Locale.getDefault()
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        Locale.setDefault(Locale.US)
    }

    @After fun restore() {
        TimeZone.setDefault(zone)
        Locale.setDefault(locale)
    }

    @Test fun `every weekday prints its own name`() {
        val names = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")
        names.forEachIndexed { offset, name ->
            val timestamp = sunday + offset * day
            assertEquals(DestinationAge.Dated(name), destinationAgeOf(timestamp, now = timestamp + 3 * day))
        }
    }

    @Test fun `recent times read as minutes, hours and yesterday`() {
        assertEquals(DestinationAge.JustNow, destinationAgeOf(sunday, now = sunday + 59_000))
        assertEquals(DestinationAge.Minutes(5), destinationAgeOf(sunday, now = sunday + 300_000))
        assertEquals(DestinationAge.Hours(2), destinationAgeOf(sunday, now = sunday + 7_200_000))
        assertEquals(DestinationAge.Yesterday, destinationAgeOf(sunday, now = sunday + day + 3_600_000))
    }

    @Test fun `a week or more reads as month and day`() {
        assertEquals(DestinationAge.Dated("11/1"), destinationAgeOf(sunday, now = sunday + 7 * day))
    }

    @Test fun `a clock moved backwards reads as just now`() {
        assertEquals(DestinationAge.JustNow, destinationAgeOf(sunday, now = sunday - day))
    }

    @Test fun `a promoted draft id still hides the running chat`() {
        val draft = "__new__${UUID.randomUUID()}"
        val real = "real-${UUID.randomUUID()}"
        ChatViewModelStore.rename(draft, real)
        val chats = listOf(chat(real), chat("other"))
        assertEquals(listOf("other"), otherChats(chats, draft).map { it.id })
    }

    @Test fun `a plain id hides itself and nothing else`() {
        val current = "plain-${UUID.randomUUID()}"
        assertEquals(listOf("other"), otherChats(listOf(chat(current), chat("other")), current).map { it.id })
    }

    private fun chat(id: String) = ChatSessionEntity(id = id, modelId = "m", createdAt = 0, updatedAt = 0)
}
