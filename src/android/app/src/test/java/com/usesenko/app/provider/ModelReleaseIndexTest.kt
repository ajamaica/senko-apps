package com.usesenko.app.provider

import com.usesenko.app.provider.ModelReleaseIndex.Rank
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelReleaseIndexTest {

    private fun rank(name: String = "m", day: Int? = null, cost: Double = 0.0, context: Int = 0) =
        Rank(releaseDay = day, outputCostPerMTok = cost, contextWindow = context, displayName = name)

    private fun sortedNames(vararg ranks: Rank) = ranks.sortedWith(ModelReleaseIndex.comparator).map { it.displayName }

    @Test
    fun `full and month-only dates pack into a day number`() {
        mapOf("2026-07-09" to 20260709, "2025-08-08" to 20250808, "2026-01" to 20260101).forEach { (raw, day) ->
            assertEquals(raw, day, ModelReleaseIndex.parseReleaseDay(raw))
        }
    }

    @Test
    fun `malformed or missing dates parse to null`() {
        listOf(null, "", "soon", "2026", "2026-13-01", "2026-07-32", "26-07-09").forEach { raw ->
            assertNull("$raw", ModelReleaseIndex.parseReleaseDay(raw))
        }
    }

    @Test
    fun `packed days compare chronologically`() {
        assertTrue(ModelReleaseIndex.parseReleaseDay("2026-03-05")!! > ModelReleaseIndex.parseReleaseDay("2026-02-24")!!)
    }

    @Test
    fun `newer releases come first`() {
        val newer = rank("new", 20260709)
        val older = rank("old", 20250808)
        assertEquals(listOf("new", "old"), sortedNames(older, newer))
        assertEquals(listOf("new", "old"), sortedNames(newer, older))
    }

    @Test
    fun `same day breaks ties by price, dearest first`() {
        assertEquals(
            listOf("sol", "terra", "luna"),
            sortedNames(rank("luna", 20260709, 1.2), rank("terra", 20260709, 12.0), rank("sol", 20260709, 30.0)),
        )
    }

    @Test
    fun `same day and price breaks ties by context window`() {
        assertEquals(
            listOf("big", "small"),
            sortedNames(rank("small", 20260709, 5.0, 128_000), rank("big", 20260709, 5.0, 1_000_000)),
        )
    }

    @Test
    fun `undated models sink below dated ones but stay in the list`() {
        val names = sortedNames(rank("custom", null, 999.0, 9_999_999), rank("dated", 20200101))
        assertEquals(listOf("dated", "custom"), names)
    }

    @Test
    fun `undated models fall back to name order`() {
        assertEquals(listOf("alpha", "beta"), sortedNames(rank("beta"), rank("alpha")))
    }

    @Test
    fun `the newest model family leads a realistic list`() {
        val newest = mapOf(
            "gpt-5.6-sol" to "2026-07-09", "gpt-5.6-terra" to "2026-07-09", "gpt-5.6-luna" to "2026-07-09",
            "gpt-5.5" to "2026-04-24", "gpt-5.4-mini" to "2026-03-19", "gpt-5.4" to "2026-03-05",
        )
        val older = mapOf(
            "gpt-5.3-codex" to "2026-02-24", "gpt-5.3-codex-spark" to "2026-02-12",
            "gpt-5.2" to "2026-01-01", "gpt-5" to "2025-08-08",
        )
        val ranks = (older + newest).map { (id, date) -> rank(id, ModelReleaseIndex.parseReleaseDay(date)) }
        val sorted = ranks.sortedWith(ModelReleaseIndex.comparator).map { it.displayName }
        assertEquals(newest.keys, sorted.take(6).toSet())
    }
}
