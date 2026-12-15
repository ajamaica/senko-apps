package com.usesenko.app.provider

/** Lazily snapshots registry release metadata for stable model-list ordering. */
object ModelReleaseIndex {
    data class Rank(
        val releaseDay: Int?,
        val outputCostPerMTok: Double,
        val contextWindow: Int,
        val displayName: String,
    )

    val comparator: Comparator<Rank> = Comparator { a, b ->
        val dates = compareValues(b.releaseDay, a.releaseDay)
        when {
            dates != 0 -> dates
            a.outputCostPerMTok != b.outputCostPerMTok -> b.outputCostPerMTok.compareTo(a.outputCostPerMTok)
            a.contextWindow != b.contextWindow -> b.contextWindow.compareTo(a.contextWindow)
            else -> a.displayName.compareTo(b.displayName, ignoreCase = true)
        }
    }

    @Volatile private var snapshot: Map<String, Rank>? = null

    @Synchronized
    fun invalidate() { snapshot = null }

    private fun registry(): Map<String, Rank> = snapshot ?: synchronized(this) {
        snapshot ?: buildMap<String, Rank> {
            for (provider in ModelsDevApi.registrySnapshot().values) {
                for ((key, model) in provider.models) {
                    val day = parseReleaseDay(model.releaseDate) ?: continue
                    val id = key.lowercase()
                    val previous = get(id)
                    if (previous == null || day > previous.releaseDay!!) {
                        put(id, Rank(day, model.outputCost ?: 0.0, model.contextWindow ?: 0, ""))
                    }
                }
            }
        }.also { snapshot = it }
    }

    fun rank(modelId: String, displayName: String, contextWindow: Int?): Rank {
        val entries = registry()
        val requestedId = modelId.trim().lowercase().substringBefore(':').substringBefore('@')
        val fullId = if (listOf("us.", "eu.", "apac.", "global.").any(requestedId::startsWith))
            requestedId.substringAfter('.') else requestedId
        val shortId = fullId.substringAfterLast('/')
        val vendorDot = shortId.substringBefore('-').indexOf('.')
        val id = if (vendorDot > 0) shortId.substring(vendorDot + 1) else shortId
        // Exact registry IDs take precedence over cross-provider family aliases.
        val matched = entries[fullId] ?: run {
            entries.entries.filter {
                val alias = it.key.substringAfterLast('/')
                id == alias || id.startsWith("$alias-")
            }.maxWithOrNull(compareBy<Map.Entry<String, Rank>> { it.key.substringAfterLast('/').length }
                .thenBy { it.value.releaseDay })?.value
        }
        return Rank(matched?.releaseDay, matched?.outputCostPerMTok ?: 0.0,
            contextWindow ?: matched?.contextWindow ?: 0, displayName)
    }

    fun parseReleaseDay(raw: String?): Int? {
        val parts = raw?.trim()?.split('-') ?: return null
        if (parts.size !in 2..3 || parts[0].length != 4) return null
        val year = parts[0].toIntOrNull() ?: return null
        val month = parts[1].toIntOrNull()?.takeIf { it in 1..12 } ?: return null
        val day = if (parts.size == 2) 1 else parts[2].toIntOrNull()?.takeIf { it in 1..31 } ?: return null
        return year * 10000 + month * 100 + day
    }
}
