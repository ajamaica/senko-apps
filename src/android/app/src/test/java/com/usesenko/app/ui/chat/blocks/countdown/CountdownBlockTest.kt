package com.usesenko.app.ui.chat.blocks.countdown

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.ZoneOffset

/** Shared fixtures: src/shared/blocks/countdown/fixtures (iOS: CountdownBlockTests). */
class CountdownBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/countdown/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = CountdownBlock.parse(c.getString("body"), ZoneOffset.UTC)
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("title"), b.title)
            assertEquals(name, e.getString("kind"), b.kind.wire)
            assertEquals(name, if (e.isNull("note")) null else e.getString("note"), b.note)
            assertEquals(name, e.getLong("target_ms"), b.target.toEpochMilli())
            assertEquals(name, e.getBoolean("target_is_day"), b.targetIsDay)
        }
    }

    @Test fun remainingCases() {
        val cases = JSONObject(fixture("remaining_cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            val expected = if (c.isNull(1)) null else c.getString(1)
            assertEquals("ms ${c.getLong(0)}", expected, CountdownCardModel.remainingText(c.getLong(0)))
        }
    }

    @Test fun remainingFromBlockAndNow() {
        val b = CountdownBlock.parse("""{"title":"T","target":"2026-10-10T12:00:00Z","kind":"timer"}""")!!
        assertEquals("1m 30s", CountdownCardModel.remainingText(b, Instant.parse("2026-10-10T11:58:30Z")))
        assertNull(CountdownCardModel.remainingText(b, Instant.parse("2026-10-10T12:00:00Z")))
    }

    @Test fun oversizeBodyIsInvalid() {
        val pad = "x".repeat(CountdownBlock.MAX_BYTES)
        assertNull(CountdownBlock.parse("""{"title":"T","target":"2026-10-10T12:00:00Z","pad":"$pad"}"""))
    }

    @Test fun cardHeightGrowsWithNote() {
        val plain = CountdownBlock.parse("""{"title":"T","target":"2026-10-10T12:00:00Z"}""")!!
        assertEquals(CountdownCardModel.cardHeightDp(plain) + 18, CountdownCardModel.cardHeightDp(plain.copy(note = "n")))
    }

    @Test fun registered() {
        assertSame(CountdownBlockRenderer, RichBlockRegistry.renderer("Countdown"))
    }
}
