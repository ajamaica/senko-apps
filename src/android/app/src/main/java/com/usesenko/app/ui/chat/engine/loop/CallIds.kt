package com.usesenko.app.ui.chat.engine.loop

/**
 * Tool-call ids of one iteration, made unique. A model can reuse an id within
 * one reply; starts and completes are numbered per raw id on their own, so
 * the n-th start of `c1` and the n-th complete of `c1` both become `c1` for
 * n = 1 and `c1-n` after that. Input deltas follow the latest start.
 *
 * Retries keep the counts (spec known bug 2); only a new iteration starts
 * them over, with a new instance.
 */
internal class CallIds {

    /** An id after renaming; [repeated] when the raw id was seen before in this role. */
    data class Renamed(val id: String, val repeated: Boolean)

    private val startCounts = HashMap<String, Int>()
    private val completeCounts = HashMap<String, Int>()
    private val latestStart = HashMap<String, String>()

    fun start(raw: String): Renamed {
        val renamed = next(startCounts, raw)
        latestStart[raw] = renamed.id
        return renamed
    }

    /** Where an input delta for [raw] goes: the id its latest start got, else [raw] itself. */
    fun inputTarget(raw: String): String = latestStart[raw] ?: raw

    fun complete(raw: String): Renamed = next(completeCounts, raw)

    private fun next(counts: HashMap<String, Int>, raw: String): Renamed {
        val n = (counts[raw] ?: 0) + 1
        counts[raw] = n
        return if (n == 1) Renamed(raw, false) else Renamed("$raw-$n", true)
    }
}
