package com.usesenko.app.ui.chat.blocks.track

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.LocalDate

/** Shared fixtures: src/shared/blocks/track/fixtures (iOS: TrackBlockTests). */
class TrackBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/track/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    @Test fun parsesValidBlock() {
        val b = TrackBlock.parse(fixture("valid.json"))!!
        assertEquals(TrackKind.PARCEL, b.kind)
        assertEquals("DHL", b.carrier)
        assertEquals("JD014600006281230704", b.id)
        assertEquals(TrackStatus.IN_TRANSIT, b.status)
        assertEquals(TrackTime.Day(LocalDate.of(2026, 10, 3)), b.eta)
        assertEquals("Leipzig, DE → Mexico City, MX", b.route)
        assertEquals(listOf("Departed facility", "Processed at hub", "Picked up"), b.events.map { it.text })
        assertEquals(Instant.ofEpochSecond(1_790_799_000), b.events[0].time)
        assertEquals("Leipzig", b.events[0].place)
        assertNull(b.events[2].place)
        assertTrue(b.sourceUrl!!.startsWith("https://www.dhl.com/"))
        assertEquals(Instant.ofEpochSecond(1_790_867_520), b.checkedAt)
        assertEquals("Check the latest status of DHL JD014600006281230704 and show it as a track card.", b.refreshPrompt)
    }

    @Test fun parsesFlightWithInstantEta() {
        val b = TrackBlock.parse(fixture("flight.json"))!!
        assertEquals(TrackKind.FLIGHT, b.kind)
        assertEquals(TrackStatus.DELAYED, b.status)
        assertEquals(TrackTime.At(Instant.ofEpochSecond(1_790_901_600)), b.eta)
        assertEquals("MEX → MAD", b.route)
        assertTrue(b.events.isEmpty())
        assertNull(b.sourceUrl)
        assertEquals(Instant.ofEpochMilli(1_790_845_920_250), b.checkedAt)
    }

    @Test fun invalidBlocks() {
        for (name in listOf("partial.txt", "malformed.json", "missing_checked_at.json", "checked_at_no_offset.json")) {
            assertNull(name, TrackBlock.parse(fixture(name)))
        }
        assertNull(TrackBlock.parse("[]"))
        assertNull(TrackBlock.parse(""))
    }

    @Test fun byteLimitIsInclusive() {
        val over = fixture("oversize.json")
        assertTrue(over.toByteArray(Charsets.UTF_8).size > TrackBlock.MAX_BYTES)
        assertNull(TrackBlock.parse(over))
        val at = fixture("at_limit.json")
        assertEquals(TrackBlock.MAX_BYTES, at.toByteArray(Charsets.UTF_8).size)
        assertEquals("X1", TrackBlock.parse(at)?.id)
    }

    private fun cases(name: String): List<JSONArray> {
        val arr = JSONObject(fixture(name)).getJSONArray("cases")
        return (0 until arr.length()).map { arr.getJSONArray(it) }
    }

    @Test fun topLevelCases() {
        val all = cases("top_level.json")
        assertTrue(all.size > 25)
        for (c in all) assertEquals(c.getString(0), c.getBoolean(1), TrackBlock.parse(c.getString(0)) != null)
    }

    @Test fun instantCases() {
        val all = cases("instant_cases.json")
        assertTrue(all.size > 30)
        for (c in all) {
            val input = c.getString(0)
            val expected = if (c.isNull(1)) null else c.getLong(1)
            assertEquals(input, expected, TrackBlock.parseInstant(input)?.toEpochMilli())
        }
    }

    @Test fun etaCases() {
        val all = cases("eta_cases.json")
        assertEquals(12, all.size)
        for (c in all) {
            val input = c.getString(0)
            val got = TrackBlock.parseTime(input)
            when {
                c.isNull(1) -> assertNull(input, got)
                c.get(1) is String -> assertEquals(input, TrackTime.Day(LocalDate.parse(c.getString(1))), got)
                else -> assertEquals(input, TrackTime.At(Instant.ofEpochMilli(c.getLong(1))), got)
            }
        }
    }

    @Test fun sourceUrlCases() {
        val all = cases("source_url_cases.json")
        assertTrue(all.size > 40)
        for (c in all) {
            val input = c.getString(0)
            val got = TrackBlock.safeUrl(input)
            assertEquals(input, c.getBoolean(1), got != null)
            if (got != null) assertEquals(input, input.trim(), got)
        }
        assertNull(TrackBlock.safeUrl(null))
    }

    @Test fun sourceUrlSchemeLowercasingIsLocaleIndependent() {
        val saved = java.util.Locale.getDefault()
        try {
            java.util.Locale.setDefault(java.util.Locale.forLanguageTag("tr-TR")) // "I".lowercase() is dotless in tr
            assertEquals("HTTPS://Example.com/Path", TrackBlock.safeUrl("HTTPS://Example.com/Path"))
        } finally {
            java.util.Locale.setDefault(saved)
        }
    }

    @Test fun textTrimmingAndCutting() {
        val b = TrackBlock.parse(fixture("text.json"))!!
        assertEquals("c".repeat(39) + "d", b.carrier)
        assertEquals("a".repeat(63) + "\uD83D\uDE00", b.id)
        assertNull(b.from)
        assertEquals("Berlin", b.to)
        assertEquals(2, b.events.size)
        assertEquals("t".repeat(199) + " ", b.events[0].text)
        assertEquals("p".repeat(79) + "\uD83D\uDE00", b.events[0].place)
        assertEquals("s".repeat(200), b.events[1].text)
        assertNull(b.events[1].place)
    }

    @Test fun enumFallbacks() {
        val all = cases("enums_cases.json")
        assertEquals(17, all.size)
        for (c in all) {
            val obj = JSONObject().put("id", "X1").put("checked_at", "2026-10-01T09:12:00Z")
            if (!c.isNull(0)) obj.put("kind", c.get(0))
            if (!c.isNull(1)) obj.put("status", c.get(1))
            val b = TrackBlock.parse(obj.toString())!!
            assertEquals("$c", c.getString(2), b.kind.wire)
            assertEquals("$c", c.getString(3), b.status.wire)
        }
        assertEquals(10, TrackStatus.entries.size)
    }

    @Test fun eventsSortedStablyNewestFirst() {
        val b = TrackBlock.parse(fixture("events_order.json"))!!
        assertEquals(listOf("later", "tie-1", "tie-2", "tie-3", "sub-ms", "oldest"), b.events.map { it.text })
    }

    @Test fun eventsCapKeepsNewestAfterValidation() {
        val b = TrackBlock.parse(fixture("events_cap.json"))!!
        assertEquals(TrackBlock.MAX_EVENTS, b.events.size)
        assertEquals("e39", b.events.first().text)
        assertEquals("e10", b.events.last().text)
    }

    @Test fun lenientFields() {
        val b = TrackBlock.parse(fixture("lenient.json"))!!
        assertEquals(TrackKind.PARCEL, b.kind)
        assertEquals(TrackStatus.UNKNOWN, b.status)
        assertEquals("An extremely long carrier name that goes", b.carrier)
        assertEquals("ABC123", b.id)
        assertNull(b.eta)
        assertNull(b.from)
        assertEquals("→ Berlin", b.route)
        assertEquals(listOf("Newest", "Middle", "Oldest"), b.events.map { it.text })
        assertEquals("Berlin", b.events[0].place)
        assertNull(b.events[1].place)
        assertNull(b.sourceUrl)
    }

    @Test fun eventsCappedNewestFirst() {
        val events = (0 until 40).joinToString(",") { i ->
            """{"time":"${"2026-09-%02dT%02d:00:00Z".format(1 + i / 24, i % 24)}","text":"e$i"}"""
        }
        val b = TrackBlock.parse("""{"id":"X1","checked_at":"2026-10-01T09:12:00Z","events":[$events]}""")!!
        assertEquals(30, b.events.size)
        assertEquals("e39", b.events.first().text)
        assertEquals("e10", b.events.last().text)
    }

    @Test fun minimalBlockAndPromptWithoutCarrier() {
        val b = TrackBlock.parse("""{"id":"X1","checked_at":"2026-10-01T09:12:00Z"}""")!!
        assertEquals(TrackKind.PARCEL, b.kind)
        assertEquals(TrackStatus.UNKNOWN, b.status)
        assertNull(b.route)
        assertEquals("Check the latest status of X1 and show it as a track card.", b.refreshPrompt)
    }

    @Test fun timeFormats() {
        assertNotNull(TrackBlock.parseInstant("2026-10-01T09:12:00Z"))
        assertNotNull(TrackBlock.parseInstant("2026-10-01T09:12:00.500+05:30"))
        assertNull(TrackBlock.parseInstant("2026-10-01T09:12:00"))
        assertNull(TrackBlock.parseInstant("2026-10-01T09:12Z"))
        assertNull(TrackBlock.parseInstant("2026-10-01T09:12:00+0200"))
        assertNull(TrackBlock.parseInstant("2026-10-01"))
        assertEquals(TrackTime.Day(LocalDate.of(2026, 2, 28)), TrackBlock.parseTime("2026-02-28"))
        assertNull(TrackBlock.parseTime("2026-02-30"))
        assertNull(TrackBlock.parseTime("soon"))
    }

    @Test fun sourceUrlMustBeHttp() {
        assertNotNull(TrackBlock.safeUrl("https://www.dhl.com/track?id=1"))
        assertNotNull(TrackBlock.safeUrl("HTTP://Example.com"))
        assertNull(TrackBlock.safeUrl("javascript:alert(1)"))
        assertNull(TrackBlock.safeUrl("ftp://example.com/x"))
        assertNull(TrackBlock.safeUrl("https://"))
        assertNull(TrackBlock.safeUrl("mailto:a@example.com"))
        assertNull(TrackBlock.safeUrl(""))
        assertNull(TrackBlock.safeUrl("https://example.com/" + "x".repeat(2100)))
        assertNull(TrackBlock.safeUrl("https://user@example.com/"))
    }

    @Test fun bodyHeightFromParsedBlock() {
        assertEquals(146, TrackBlock.bodyHeightDp(TrackBlock.parse(fixture("valid.json"))!!))
        assertEquals(108, TrackBlock.bodyHeightDp(TrackBlock.parse(fixture("flight.json"))!!))
        assertEquals(68, TrackBlock.bodyHeightDp(TrackBlock.parse("""{"id":"X1","checked_at":"2026-10-01T09:12:00Z"}""")!!))
    }

    @Test fun trackIsRegistered() {
        assertSame(TrackBlockRenderer, RichBlockRegistry.renderer("track"))
        assertEquals(TrackBlock.MAX_BYTES, TrackBlockRenderer.maxBytes)
    }

    /** `home` is iOS only (spec 8): Android must never render it as a card. */
    @Test fun homeIsNotRegistered() { assertNull(RichBlockRegistry.renderer("home")) }
}
