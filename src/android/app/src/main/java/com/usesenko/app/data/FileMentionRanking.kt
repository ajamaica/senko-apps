package com.usesenko.app.data

import com.usesenko.app.data.FileMentionIndex.Entry

/** Ranking only: the caller supplies the published scan snapshot and the clock. */
internal object FileMentionRanking {
    private const val RECENCY_WINDOW = 56L * 24 * 60 * 60 * 1000
    private val boundaries = setOf('_', '-', ' ', '.', '/')
    private val roots = listOf("/var/senko/skills/", "/var/senko/mounts/", "/var/senko/shared/")

    fun isScopeRoot(entry: Entry): Boolean = entry.isDirectory && roots.any { prefix ->
        entry.linuxPath.startsWith(prefix) &&
            entry.linuxPath.removePrefix(prefix).let { it.isNotEmpty() && '/' !in it }
    }

    private data class Match(val entry: Entry, val score: Int)

    fun rank(entries: List<Entry>, query: String, limit: Int, now: Long): List<Entry> {
        // Android deliberately preserves spaces in a nonblank query.
        if (query.isBlank()) return entries.take(limit)
        val wanted = query.lowercase()
        return entries.mapNotNull { entry ->
            val tier = tier(entry, wanted)
            if (tier == 0) return@mapNotNull null
            val age = (now - entry.modifiedAt).coerceAtLeast(0L)
            val freshness = (80.0 * (1.0 - (age.toDouble() / RECENCY_WINDOW).coerceIn(0.0, 1.0))).toInt()
            Match(entry, tier + entry.scope.rankBoost + freshness + if (isScopeRoot(entry)) 50 else 0)
        }.sortedWith(
            compareByDescending<Match> { it.score }
                .thenBy { it.entry.scope.order }
                .thenByDescending { it.entry.modifiedAt }
                .thenBy { it.entry.linuxPath.length },
        ).take(limit).map { it.entry }
    }

    private fun tier(entry: Entry, wanted: String): Int {
        val name = entry.basename.lowercase()
        val stem = name.substringBeforeLast('.', missingDelimiterValue = name)
        if (name == wanted) return 10_000
        if (stem.isNotEmpty() && stem == wanted) return 9_000
        if (name.startsWith(wanted)) return 7_000
        if (wanted in name) {
            val atBoundary = name.indices.any { offset ->
                (offset == 0 || name[offset - 1] in boundaries) && name.startsWith(wanted, offset)
            }
            return if (atBoundary) 6_000 else 4_000
        }
        val path = entry.linuxPath.lowercase()
        if (wanted !in path) return 0
        return if (path.split('/').any { wanted in it }) 2_000 else 1_000
    }
}
