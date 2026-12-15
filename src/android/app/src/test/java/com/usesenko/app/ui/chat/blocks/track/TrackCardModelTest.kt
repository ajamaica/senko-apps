package com.usesenko.app.ui.chat.blocks.track

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.util.Locale

/** Mirrors iOS TrackCardTests (display logic only; no view construction). */
class TrackCardModelTest {
    private val en = Locale.US
    private val utc = ZoneId.of("UTC")

    private fun block(name: String): TrackBlock {
        val path = "shared/blocks/track/fixtures/$name"
        val text = File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
        return TrackBlock.parse(text)!!
    }

    @Test fun statusRoles() {
        assertEquals(TrackStatusRole.POSITIVE, TrackCardModel.role(TrackStatus.DELIVERED))
        assertEquals(TrackStatusRole.POSITIVE, TrackCardModel.role(TrackStatus.LANDED))
        assertEquals(TrackStatusRole.WARNING, TrackCardModel.role(TrackStatus.DELAYED))
        assertEquals(TrackStatusRole.WARNING, TrackCardModel.role(TrackStatus.EXCEPTION))
        assertEquals(TrackStatusRole.NEGATIVE, TrackCardModel.role(TrackStatus.CANCELLED))
        assertEquals(TrackStatusRole.NEUTRAL, TrackCardModel.role(TrackStatus.UNKNOWN))
        for (s in listOf(TrackStatus.SCHEDULED, TrackStatus.IN_TRANSIT, TrackStatus.OUT_FOR_DELIVERY, TrackStatus.DEPARTED)) {
            assertEquals(s.wire, TrackStatusRole.ACTIVE, TrackCardModel.role(s))
        }
    }

    @Test fun dayEtaShowsDateWithoutTimeAndNeverShifts() {
        val day = TrackTime.Day(java.time.LocalDate.of(2026, 10, 3))
        for (zone in listOf("Pacific/Kiritimati", "UTC", "Pacific/Pago_Pago")) {
            assertEquals(zone, "Oct 3, 2026", TrackCardModel.timeText(day, en, ZoneId.of(zone)))
        }
    }

    @Test fun instantEtaAndAsOfShowTimeInDeviceZone() {
        val flight = block("flight.json") // eta 2026-10-02T00:40:00Z, checked_at 2026-10-01T15:12:00.250Z-ish
        val eta = flight.eta!!
        val inUtc = TrackCardModel.timeText(eta, en, utc)
        assertTrue(inUtc, inUtc.contains("Oct 2, 2026") && inUtc.contains("12:40"))
        assertTrue(TrackCardModel.timeText(eta, en, ZoneId.of("America/Mexico_City")).contains("Oct 1, 2026"))
        val asOf = TrackCardModel.instantText(Instant.parse("2026-10-01T09:12:00Z"), en, utc)
        assertTrue(asOf, asOf.contains("Oct 1, 2026") && asOf.contains("9:12"))
    }

    @Test fun timelineIsNewestFirstWithLatestMarked() {
        val rows = TrackCardModel.timeline(block("valid.json"))
        assertEquals(listOf("Departed facility", "Processed at hub", "Picked up"), rows.map { it.first.text })
        assertEquals(listOf(true, false, false), rows.map { it.second })
        assertTrue(rows.zipWithNext().all { (a, b) -> a.first.time > b.first.time })
        assertTrue(TrackCardModel.timeline(block("flight.json")).isEmpty())
    }

    @Test fun eventSubtitleJoinsPlaceAndTime() {
        val rows = TrackCardModel.timeline(block("valid.json"))
        val withPlace = TrackCardModel.eventSubtitle(rows[0].first, en, utc)
        assertTrue(withPlace, withPlace.startsWith("Leipzig · Sep 30, 2026"))
        val noPlace = TrackCardModel.eventSubtitle(rows[2].first, en, utc)
        assertTrue(noPlace, noPlace.startsWith("Sep 29, 2026") && !noPlace.contains("·"))
    }

    @Test fun onlyParsedSourceUrlIsOffered() {
        assertEquals("www.dhl.com", java.net.URI(block("valid.json").sourceUrl!!).host)
        assertEquals(null, block("lenient.json").sourceUrl) // javascript: dropped by the parser
    }
}
