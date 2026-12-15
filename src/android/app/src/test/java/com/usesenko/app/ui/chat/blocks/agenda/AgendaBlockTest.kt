package com.usesenko.app.ui.chat.blocks.agenda

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneOffset

class AgendaBlockTest {
    private val zone = ZoneOffset.ofHours(-6)

    private fun fixture(name: String): String {
        val path = "shared/blocks/agenda/fixtures/$name"
        return (File("../../$path").takeIf { it.exists() } ?: File("../../../$path")).readText()
    }

    private fun ms(iso: String) = OffsetDateTime.parse(iso).toInstant().toEpochMilli()

    private fun event(start: String, end: String? = null, allDay: Boolean = false) =
        AgendaEvent(null, "Lunch", ms(start), end?.let(::ms), allDay, null, null, null)

    @Test fun parsesValidBlockAndDropsInvalidEvents() {
        val block = AgendaBlock.parse(fixture("valid.json"), zone)!!
        assertEquals("Today", block.title)
        assertFalse(block.draft)
        assertEquals(listOf("Dentist", "Team sync", "Holiday", "Numeric id"), block.events.map { it.title })
        assertEquals(listOf("ABC123", "DEF456", "HOL1", null), block.events.map { it.id })
        assertEquals(listOf("#3B82F6", null, "#22C55E", null), block.events.map { it.color })
        assertEquals(ms("2026-10-01T21:00:00Z"), block.events[0].startMs)
        assertEquals(ms("2026-10-01T22:00:00Z"), block.events[0].endMs)
        assertEquals("Av. Reforma 222", block.events[0].location)
        assertEquals("Personal", block.events[0].calendar)
        assertTrue(block.events[2].allDay)
        assertNull(block.events[3].endMs)
    }

    @Test fun draftKeepsOneEventWithoutId() {
        val block = AgendaBlock.parse(fixture("draft.json"), zone)!!
        assertTrue(block.draft)
        assertEquals(1, block.events.size)
        assertNull(block.events[0].id)
        assertEquals("Lunch with Ana", block.events[0].title)
    }

    @Test fun invalidBlocksFallBackToCode() {
        for (name in listOf("draft_two_events.json", "future_version.json", "malformed.json", "partial.txt", "oversize.json")) {
            assertNull(name, AgendaBlock.parse(fixture(name), zone))
        }
        assertTrue(fixture("oversize.json").toByteArray().size > AgendaBlock.MAX_BYTES)
    }

    @Test fun emptyEventsIsValid() {
        assertEquals(emptyList<AgendaEvent>(), AgendaBlock.parse(fixture("empty.json"), zone)!!.events)
    }

    @Test fun createArgsMatchSharedFixture() {
        val f = JSONObject(fixture("create_args.json"))
        val fixtureZone = ZoneOffset.ofTotalSeconds(f.getInt("offset_seconds"))
        val cases = f.getJSONArray("cases")
        assertEquals(6, cases.length())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val block = AgendaBlock.parse(fixture(c.getString("fixture")), fixtureZone)!!
            val expected = c.getJSONArray("android").let { a -> (0 until a.length()).map { a.getString(it) } }
            assertEquals(c.getString("fixture"), expected, AgendaBlock.createArgs(block.events[0], fixtureZone))
        }
    }

    @Test fun timedEventWithoutEndUsesOneHour() {
        assertEquals(
            listOf("create", "--title=Lunch", "--start=2026-10-03T13:00:00-06:00", "--end=2026-10-03T14:00:00-06:00"),
            AgendaBlock.createArgs(event("2026-10-03T13:00:00-06:00"), zone),
        )
    }

    @Test fun fencedMarkdownRoundTrips() {
        val block = AgendaBlock.parse(fixture("valid.json"), zone)!!
        val md = block.fencedMarkdown(zone)
        assertTrue(md.startsWith("```agenda\n") && md.endsWith("\n```"))
        assertEquals(block, AgendaBlock.parse(md.removePrefix("```agenda\n").removeSuffix("\n```"), zone))
    }

    @Test fun fittingCapsEventsTitlesAndBytes() {
        val events = (0 until 60).map {
            AgendaEvent("id$it", "t".repeat(300), ms("2026-10-01T09:00:00-06:00"), null, false, "l".repeat(300), "Work", "#abcdef")
        }
        val block = AgendaBlock.fitting(events, null, false, zone)!!
        assertTrue(block.events.size <= AgendaBlock.MAX_EVENTS)
        assertTrue(block.body(zone).toByteArray().size <= AgendaBlock.MAX_BYTES)
        assertEquals(AgendaBlock.MAX_TITLE, block.events[0].title.length)
        assertEquals(AgendaBlock.MAX_LOCATION, block.events[0].location!!.length)
        assertEquals("#ABCDEF", block.events[0].color)
        assertNull(AgendaBlock.fitting(emptyList(), null, true, zone))
        assertEquals(emptyList<AgendaEvent>(), AgendaBlock.fitting(emptyList(), null, false, zone)!!.events)
    }

    @Test fun createdEventIdReadsRawAndEnvelopeOutput() {
        assertEquals("123", AgendaBlock.createdEventId("{\n  \"id\": 123,\n  \"title\": \"x\"\n}\n"))
        assertEquals("E1", AgendaBlock.createdEventId("""{"ok":true,"data":{"id":"E1"}}"""))
        assertNull(AgendaBlock.createdEventId("""{"id": -1}"""))
        assertNull(AgendaBlock.createdEventId("saved"))
    }

    @Test fun normalizedColor() {
        assertEquals("#3B82F6", AgendaBlock.normalizedColor("#3b82f6"))
        assertNull(AgendaBlock.normalizedColor("3B82F6"))
        assertNull(AgendaBlock.normalizedColor("#GGGGGG"))
    }

    @Test fun headingAndTimeText() {
        val labels = AgendaLabels("Today", "Tomorrow", "Calendar", "New event", "All day")
        val today = LocalDate.of(2026, 10, 1)
        val a = event("2026-10-01T15:00:00-06:00", "2026-10-01T16:00:00-06:00")
        val b = event("2026-10-02T10:00:00-06:00")
        val c = event("2026-10-05T10:00:00-06:00")
        fun heading(block: AgendaBlock) = AgendaFormat.heading(block, today, zone, labels) { "D${it.dayOfMonth}" }
        assertEquals("Work", heading(AgendaBlock("Work", listOf(a), false)))
        assertEquals("Today", heading(AgendaBlock(null, listOf(a), false)))
        assertEquals("Today – Tomorrow", heading(AgendaBlock(null, listOf(a, b), false)))
        assertEquals("D5", heading(AgendaBlock(null, listOf(c), false)))
        assertEquals("Calendar", heading(AgendaBlock(null, emptyList(), false)))
        assertEquals("New event", heading(AgendaBlock(null, listOf(a), true)))
        assertTrue(AgendaFormat.spansDays(AgendaBlock(null, listOf(a, b), false), zone))
        val fmt: (Long) -> String = { if (it == a.startMs) "3PM" else "4PM" }
        assertEquals("3PM – 4PM", AgendaFormat.timeText(a, labels, fmt, null))
        assertEquals("Thu 3PM – 4PM", AgendaFormat.timeText(a, labels, fmt, "Thu"))
        assertEquals("All day", AgendaFormat.timeText(a.copy(allDay = true), labels, fmt, null))
    }

    @Test fun cardHeights() {
        val one = event("2026-10-01T15:00:00-06:00")
        assertEquals(96, AgendaLayout.cardHeightDp(AgendaBlock(null, emptyList(), false)))
        assertEquals(192, AgendaLayout.cardHeightDp(AgendaBlock(null, List(3) { one }, false)))
        assertEquals(464, AgendaLayout.cardHeightDp(AgendaBlock(null, List(20) { one }, false)))
        assertEquals(192, AgendaLayout.cardHeightDp(AgendaBlock(null, listOf(one), true)))
        assertNotNull(CalendarBlockDates.parse("2026-10-05", zone))
        assertEquals("2026-10-05T00:00:00-06:00", CalendarBlockDates.format(CalendarBlockDates.parse("2026-10-05", zone)!!, zone))
    }

    private fun cases(name: String): List<org.json.JSONArray> {
        val a = JSONObject(fixture(name)).getJSONArray("cases")
        return (0 until a.length()).map { a.getJSONArray(it) }
    }

    @Test fun dateCasesMatchSharedFixture() {
        val cs = cases("date_cases.json")
        assertTrue(cs.size > 30)
        for (c in cs) {
            val expected = if (c.isNull(1)) null else c.getLong(1)
            assertEquals(c.getString(0), expected, CalendarBlockDates.parse(c.getString(0), ZoneOffset.UTC))
        }
    }

    @Test fun topLevelCasesMatchSharedFixture() {
        for (c in cases("top_level.json")) {
            assertEquals(c.getString(0), c.getBoolean(1), AgendaBlock.parse(c.getString(0), ZoneOffset.UTC) != null)
        }
    }

    @Test fun limitsFilterBeforeCapping() {
        val block = AgendaBlock.parse(fixture("limits.json"), ZoneOffset.UTC)!!
        assertEquals(50, block.events.size)
        assertEquals("Event 51", block.events.last().title)
        assertEquals("id51", block.events.last().id)
    }

    @Test fun atLimitBodyIsAcceptedAndTextIsCut() {
        assertEquals(16384, fixture("at_limit.json").toByteArray().size)
        assertEquals("Dentist", AgendaBlock.parse(fixture("at_limit.json"), ZoneOffset.UTC)!!.events.single().title)
        val text = AgendaBlock.parse(fixture("text.json"), ZoneOffset.UTC)!!
        assertEquals("a".repeat(79) + " ", text.title)
        assertEquals("t".repeat(119) + "\uD83D\uDE00", text.events[0].title)
        assertEquals(60, text.events[0].calendar!!.length)
        assertEquals("s".repeat(119) + " ", text.events[1].title)
        assertEquals("Short", text.events[2].title)
    }

    @Test fun lenientFixtureDropsBadFieldsNotEvents() {
        val block = AgendaBlock.parse(fixture("lenient.json"), ZoneOffset.UTC)!!
        assertNull(block.title)
        assertEquals(8, block.events.size)
        val byTitle = block.events.associateBy { it.title }
        assertEquals(byTitle["End before start"]!!.startMs, byTitle["End before start"]!!.endMs)
        assertNull(byTitle["Bad end"]!!.endMs)
        assertFalse(byTitle["Flags"]!!.allDay)
        assertNull(byTitle["Flags"]!!.color)
        assertNull(byTitle["Padded color"]!!.color)
        assertNull(byTitle["Empty id"]!!.id)
        assertNull(byTitle["Typed"]!!.id)
    }
}
