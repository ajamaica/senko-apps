package com.usesenko.app.data.repository

/** Partial UI orders precede unmentioned records; null means no publication is needed. */
internal object ProviderConfigOrder {
    fun <T : Any> reorder(current: List<T>, requested: List<String>, id: (T) -> String): List<T>? {
        val requestedIds = requested.toHashSet()
        val remaining = LinkedHashMap<String, T>()
        for (record in current) {
            val key = id(record)
            // Preserve imported duplicate-record behavior: explicit IDs use the
            // last record; unmentioned IDs keep their first record and position.
            if (key in requestedIds) remaining[key] = record else remaining.putIfAbsent(key, record)
        }
        val result = buildList {
            for (key in requested) remaining.remove(key)?.let(::add)
            addAll(remaining.values)
        }
        return result.takeUnless { ordered ->
            ordered.size == current.size && ordered.indices.all { id(ordered[it]) == id(current[it]) }
        }
    }
}
