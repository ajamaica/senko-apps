package com.usesenko.app.office.sheets.charts

import android.graphics.Picture
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap

/**
 * Each chart's display list recorded once as a [Picture] (R5e I4): the grid replays the picture on every frame, so a
 * scroll never parses or measures a list again. A chart is recorded again only when its display list is a new one
 * (the cache is by instance: [ChartCache] hands back the same list until the chart changes), and the recording runs
 * off the main thread on a painter of its own ([ChartPainter]'s paints are for one thread).
 *
 * [update] is called from one coroutine at a time (the grid's effect restarts it); the [Picture]s it returns are
 * only read afterwards.
 */
class ChartPictures {
    private class Entry(val display: ChartDisplay, val note: String?, val picture: Picture)

    private val entries = HashMap<Long, Entry>()

    /** How many pictures were recorded since the start (a test counts them). */
    var recordings = 0
        private set

    /**
     * The picture of each chart in [displays]: those already recorded for the same list and [shortened] note are kept,
     * the others are recorded now (concurrently with one painter each is too much for the phone: one painter, in order,
     * on a background thread), and the charts no longer in [displays] are dropped.
     */
    suspend fun update(displays: Map<Long, ChartDisplay>, shortened: String): Map<Long, Picture> {
        val todo = displays.filter { (id, d) -> entries[id].let { it == null || it.display !== d || it.note != note(d, shortened) } }
        if (todo.isNotEmpty()) {
            // Each finished picture is kept even when the update is cancelled part-way (a newer list of displays arrived):
            // the next call then records only what is left. A cancelled recording stops between charts, never in one.
            val made = ConcurrentHashMap<Long, Entry>()
            try {
                withContext(Dispatchers.Default) {
                    val painter = ChartPainter()
                    for ((id, d) in todo) {
                        ensureActive()
                        made[id] = Entry(d, note(d, shortened), painter.record(d, note(d, shortened)))
                    }
                }
            } finally {
                entries.putAll(made)
                recordings += made.size
            }
        }
        entries.keys.retainAll(displays.keys)
        return displays.keys.associateWith { entries.getValue(it).picture }
    }

    private fun note(d: ChartDisplay, shortened: String): String? = if (d.truncated) shortened else null
}
