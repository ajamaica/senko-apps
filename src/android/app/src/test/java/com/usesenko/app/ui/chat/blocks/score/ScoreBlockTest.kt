package com.usesenko.app.ui.chat.blocks.score

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/score/fixtures (iOS: ScoreBlockTests). */
class ScoreBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/score/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.long(key: String): Long? = if (isNull(key)) null else getLong(key)
    private fun JSONArray.str(i: Int): String? = if (isNull(i)) null else getString(i)
    private fun JSONArray.int(i: Int): Int? = if (isNull(i)) null else getInt(i)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = ScoreBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("sport"), b.sport.wire)
            assertEquals(name, e.str("league"), b.league)
            assertEquals(name, e.getString("status"), b.status.wire)
            assertEquals(name, e.str("clock"), b.clock)
            assertEquals(name, e.str("venue"), b.venue)
            assertEquals(name, e.str("source_url"), b.sourceUrl)
            assertEquals(name, e.long("start_ms"), b.start?.toEpochMilli())
            assertEquals(name, e.long("checked_at_ms"), b.checkedAt?.toEpochMilli())
            for ((key, team) in listOf("home" to b.home, "away" to b.away)) {
                val t = e.getJSONArray(key)
                assertEquals("$name $key", listOf(t.str(0), t.str(1), t.int(2)), listOf(team.name, team.abbr, team.score))
            }
            val periods = e.getJSONArray("periods")
            assertEquals(name, (0 until periods.length()).map { periods.getJSONArray(it).let { p -> listOf(p.str(0), p.int(1), p.int(2)) } },
                b.periods.map { listOf(it.label, it.home, it.away) })
            val events = e.getJSONArray("events")
            assertEquals(name, (0 until events.length()).map { events.getJSONArray(it).let { v -> listOf(v.str(0), v.str(1), v.str(2)) } },
                b.events.map { listOf(it.time, it.team?.wire, it.text) })
            assertEquals(name, e.str("winner"), b.winner?.wire)
            assertEquals(name, e.getString("refresh"), b.refreshPrompt)
        }
    }

    @Test fun layout() {
        val live = ScoreBlock.parse("""{"status":"live","home":{"name":"H"},"away":{"name":"A"}}""")!!
        assertEquals(12 + 28 + 64 + 16, ScoreCardModel.bodyHeightDp(live))
        val scheduled = ScoreBlock.parse("""{"status":"scheduled","home":{"name":"H"},"away":{"name":"A"},"start":"2026-10-12T20:20:00Z"}""")!!
        assertEquals(true, ScoreCardModel.showsStart(scheduled))
        assertEquals(12 + 28 + 64 + 20 + 16, ScoreCardModel.bodyHeightDp(scheduled))
        assertEquals(false, ScoreCardModel.showsStart(scheduled.copy(status = ScoreStatus.FINAL)))
        assertEquals("-", ScoreCardModel.cell(null))
        assertEquals("7", ScoreCardModel.cell(7))
        assertEquals("H", live.home.label)
    }

    @Test fun registered() {
        assertSame(ScoreBlockRenderer, RichBlockRegistry.renderer("score"))
    }
}
