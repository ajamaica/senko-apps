package com.usesenko.app.sandbox.offload

import com.usesenko.app.ui.chat.blocks.agenda.AgendaBlock
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.OffsetDateTime
import java.time.ZoneOffset

class CalendarCommandTest {
    private val zone = ZoneOffset.ofHours(-6)

    private fun ms(iso: String) = OffsetDateTime.parse(iso).toInstant().toEpochMilli()
    private fun args(vararg a: String) = OffloadArgs(a.toList(), CalendarCommand.BOOLEAN_FLAGS)
    private fun ok(p: CalendarCommand.CreateParse) = (p as CalendarCommand.CreateParse.Ok).spec
    private fun block(md: String) = AgendaBlock.parse(md.removePrefix("```agenda\n").removeSuffix("\n```"), zone)!!

    private fun fixture(name: String): String {
        val path = "shared/blocks/agenda/fixtures/$name"
        return (File("../../$path").takeIf { it.exists() } ?: File("../../../$path")).readText()
    }

    @Test fun hexColorDropsAlpha() {
        assertEquals("#3B82F6", CalendarCommand.hexColor(0xFF3B82F6.toInt()))
        assertEquals("#000000", CalendarCommand.hexColor(0xFF000000.toInt()))
    }

    @Test fun listRowsBecomeAgendaBlock() {
        val rows = listOf(
            CalendarCommand.EventRow(101, "Dentist", ms("2026-10-01T15:00:00-06:00"), ms("2026-10-01T16:00:00-06:00"), false,
                "Av. Reforma 222", "Personal", "#3B82F6"),
            // Provider all-day rows: UTC midnights, exclusive end.
            CalendarCommand.EventRow(102, "Holiday", ms("2026-10-02T00:00:00Z"), ms("2026-10-03T00:00:00Z"), true, "", "Holidays", null),
            CalendarCommand.EventRow(103, "", ms("2026-10-01T10:00:00-06:00"), ms("2026-10-01T11:00:00-06:00"), false, null, null, null),
        )
        val b = block(CalendarCommand.agendaBlock(rows, draft = false, zone = zone))
        assertFalse(b.draft)
        assertEquals(listOf("101", "102"), b.events.map { it.id })
        assertEquals(listOf("#3B82F6", null), b.events.map { it.color })
        assertNull(b.events[1].location)
        assertTrue(b.events[1].allDay)
        assertEquals(ms("2026-10-02T00:00:00-06:00"), b.events[1].startMs)
        assertEquals(ms("2026-10-02T00:00:00-06:00"), b.events[1].endMs)
    }

    @Test fun recurringRowWithoutEndKeepsStartOnly() {
        val row = CalendarCommand.EventRow(7, "Standup", ms("2026-10-01T09:00:00-06:00"), 0L, false, null, "Work", null)
        assertNull(CalendarCommand.toAgendaEvent(row, zone, draft = false).endMs)
    }

    @Test fun emptyListStillEmitsBlockButEmptyDraftDoesNot() {
        assertEquals(0, block(CalendarCommand.agendaBlock(emptyList(), draft = false, zone = zone)).events.size)
        assertEquals("", CalendarCommand.agendaBlock(emptyList(), draft = true, zone = zone))
    }

    @Test fun parseCreateValidatesLikeCreate() {
        assertEquals(CalendarCommand.CreateParse.Invalid("android-calendar create: --title is required"),
            CalendarCommand.parseCreate(args("create", "--start=2026-10-03T13:00"), zone))
        assertEquals(CalendarCommand.CreateParse.Invalid("android-calendar create: --start is required"),
            CalendarCommand.parseCreate(args("create", "--title=X"), zone))
        assertEquals(CalendarCommand.CreateParse.Invalid("android-calendar: invalid --start 'soon'"),
            CalendarCommand.parseCreate(args("create", "--title=X", "--start=soon"), zone))
        assertEquals(CalendarCommand.CreateParse.Invalid("android-calendar: invalid --end 'later'"),
            CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00", "--end=later", "--dry-run"), zone))
        assertEquals(CalendarCommand.CreateParse.Invalid("android-calendar create: --end must not be before --start"),
            CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00", "--end=2026-10-03T12:00", "--dry-run"), zone))
        val spec = ok(CalendarCommand.parseCreate(args("create", "--title", "Call", "--start", "2026-10-03T13:00:00-06:00"), zone))
        assertEquals(ms("2026-10-03T14:00:00-06:00"), spec.endMs)
        assertFalse(spec.allDay)
    }

    @Test fun allDayCreateUsesUtcMidnightsWithExclusiveEnd() {
        val spec = ok(CalendarCommand.parseCreate(args("create", "--title=Conference", "--start=2026-10-05", "--end=2026-10-06", "--all-day"), zone))
        assertTrue(spec.allDay)
        assertEquals(ms("2026-10-05T00:00:00Z"), spec.startMs)
        assertEquals(ms("2026-10-07T00:00:00Z"), spec.endMs)
        val oneDay = ok(CalendarCommand.parseCreate(args("create", "--title=Off", "--start=2026-10-05", "--all-day"), zone))
        assertEquals(ms("2026-10-06T00:00:00Z"), oneDay.endMs)
    }

    @Test fun cardArgsRoundTripThroughParseCreate() {
        val f = JSONObject(fixture("create_args.json"))
        val cases = f.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val event = AgendaBlock.parse(fixture(c.getString("fixture")), zone)!!.events[0]
            val argv = c.getJSONArray("android").let { a -> (0 until a.length()).map { a.getString(it) } }
            val spec = ok(CalendarCommand.parseCreate(OffloadArgs(argv, CalendarCommand.BOOLEAN_FLAGS), zone))
            assertEquals(event.title, spec.title)
            assertEquals(event.allDay, spec.allDay)
            assertEquals(event.location, spec.location)
            // And back: the draft block made from the parsed spec shows the same event.
            val shown = block(CalendarCommand.dryRunOutput(spec, 1, event.calendar, event.color, true, zone).getString("agenda_block")).events[0]
            // The card's args always carry an explicit end, so a fixture without one shows the derived end.
            assertEquals(event.copy(id = null, endMs = event.endMs ?: shown.endMs), shown)
        }
    }

    @Test fun dryRunOutputDescribesTheDraft() {
        val timed = ok(CalendarCommand.parseCreate(args("create", "--title=Lunch", "--start=2026-10-03T13:00:00-06:00",
            "--end=2026-10-03T14:30:00-06:00", "--location=Café"), zone))
        val out = CalendarCommand.dryRunOutput(timed, 7, "Personal", "#3B82F6", block = true, zone = zone)
        assertTrue(out.getBoolean("dry_run"))
        assertEquals("2026-10-03T13:00:00-06:00", out.getString("start"))
        assertEquals("2026-10-03T14:30:00-06:00", out.getString("end"))
        assertEquals(7L, out.getLong("calendar_id"))
        assertEquals("Café", out.getString("location"))
        val draft = block(out.getString("agenda_block"))
        assertTrue(draft.draft)
        assertEquals("Personal", draft.events[0].calendar)
        assertEquals("#3B82F6", draft.events[0].color)

        val allDay = ok(CalendarCommand.parseCreate(args("create", "--title=Off", "--start=2026-10-05", "--end=2026-10-06", "--all-day"), zone))
        val o2 = CalendarCommand.dryRunOutput(allDay, 7, "Personal", null, block = false, zone = zone)
        assertEquals("2026-10-05", o2.getString("start"))
        assertEquals("2026-10-06", o2.getString("end"))
        assertFalse(o2.has("agenda_block"))
    }

    @Test fun parseDateKeepsRelativeShorthand() {
        assertEquals(1_000L + 2 * 3_600_000L, CalendarCommand.parseDate("+2h", zone, now = 1_000L))
        assertEquals(1_000_000_000L - 86_400_000L, CalendarCommand.parseDate("-1d", zone, now = 1_000_000_000L))
        assertEquals(ms("2026-10-05T00:00:00-06:00"), CalendarCommand.parseDate("2026-10-05", zone))
    }

    @Test fun allDayEndRejectsReversedRange() {
        assertEquals(CalendarCommand.CreateParse.Invalid("android-calendar create: --end must not be before --start"),
            CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-06", "--end=2026-10-05", "--all-day"), zone))
    }

    @Test fun allDayEndAtMonthAndYearBoundaryIsExclusive() {
        val month = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-30", "--end=2026-10-31", "--all-day"), zone))
        assertEquals(ms("2026-11-01T00:00:00Z"), month.endMs)
        val year = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-12-31", "--end=2026-12-31", "--all-day"), zone))
        assertEquals(ms("2026-12-31T00:00:00Z"), year.startMs)
        assertEquals(ms("2027-01-01T00:00:00Z"), year.endMs)
        val leap = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2028-02-29", "--all-day"), zone))
        assertEquals(ms("2028-03-01T00:00:00Z"), leap.endMs)
    }

    @Test fun plainCreateKeepsOldLeniency() {
        // Reversed end is passed through; an unparseable --end falls back to start + 1h.
        val reversed = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00:00-06:00", "--end=2026-10-03T12:00:00-06:00"), zone))
        assertEquals(ms("2026-10-03T12:00:00-06:00"), reversed.endMs)
        val bad = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00:00-06:00", "--end=later"), zone))
        assertEquals(ms("2026-10-03T14:00:00-06:00"), bad.endMs)
    }

    @Test fun draftBlockIsOmittedWithWarningWhenNotesOrAlarmWouldBeLost() {
        val withAlarm = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00:00-06:00", "--alarm=10", "--dry-run", "--block"), zone))
        val o1 = CalendarCommand.dryRunOutput(withAlarm, 1, "Personal", null, block = true, zone = zone)
        assertFalse(o1.has("agenda_block"))
        assertTrue(o1.getString("_warning").startsWith("agenda_block omitted"))
        val withNotes = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00:00-06:00", "--notes=hi", "--dry-run"), zone))
        assertTrue(CalendarCommand.draftBlockOmissionReason(withNotes) != null)
        // Without --block there is nothing to warn about.
        assertFalse(CalendarCommand.dryRunOutput(withNotes, 1, "Personal", null, block = false, zone = zone).has("_warning"))
        val simple = ok(CalendarCommand.parseCreate(args("create", "--title=X", "--start=2026-10-03T13:00:00-06:00"), zone))
        assertNull(CalendarCommand.draftBlockOmissionReason(simple))
    }

    @Test fun allDayRowsMatchLocalRangeByUtcDate() {
        val today = ms("2026-10-01T00:00:00-06:00") to ms("2026-10-02T00:00:00-06:00")
        fun allDay(day: String, nextDay: String) = CalendarCommand.EventRow(1, "X", ms("${day}T00:00:00Z"), ms("${nextDay}T00:00:00Z"), true, null, null, null)
        assertFalse(CalendarCommand.inRange(allDay("2026-10-02", "2026-10-03"), today.first, today.second, zone))
        assertTrue(CalendarCommand.inRange(allDay("2026-10-01", "2026-10-02"), today.first, today.second, zone))
        // Multi-day all-day event covering today.
        assertTrue(CalendarCommand.inRange(allDay("2026-09-30", "2026-10-03"), today.first, today.second, zone))
        assertFalse(CalendarCommand.inRange(allDay("2026-09-30", "2026-10-01"), today.first, today.second, zone))
    }

    @Test fun timedRowsKeepInstantRangeCheck() {
        val s = ms("2026-10-01T00:00:00-06:00")
        val e = ms("2026-10-02T00:00:00-06:00")
        fun timed(start: Long) = CalendarCommand.EventRow(1, "X", start, start + 1000, false, null, null, null)
        assertTrue(CalendarCommand.inRange(timed(s), s, e, zone))
        assertTrue(CalendarCommand.inRange(timed(e), s, e, zone))
        assertFalse(CalendarCommand.inRange(timed(e + 1), s, e, zone))
        assertFalse(CalendarCommand.inRange(timed(s - 1), s, e, zone))
    }

    @Test fun createdAllDayEventReportsLocalMidnights() {
        val spec = ok(CalendarCommand.parseCreate(args("create", "--title=Conf", "--start=2026-10-05", "--end=2026-10-06", "--all-day"), zone))
        val (s, e) = CalendarCommand.createdTimes(spec, zone)
        assertEquals(ms("2026-10-05T00:00:00-06:00"), s)
        assertEquals(ms("2026-10-06T00:00:00-06:00"), e)
        val timed = ok(CalendarCommand.parseCreate(args("create", "--title=T", "--start=2026-10-05T10:00:00-06:00"), zone))
        assertEquals(timed.startMs to timed.endMs, CalendarCommand.createdTimes(timed, zone))
    }
}
