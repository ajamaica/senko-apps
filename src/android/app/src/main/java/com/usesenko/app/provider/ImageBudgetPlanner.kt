package com.usesenko.app.provider

/** Selects occurrences, not image identities; callers decide how to represent repeated images. */
internal object ImageBudgetPlanner {
    data class Selection(
        val keptIndices: List<Int>,
        val droppedIndices: List<Int>,
        val keptBytes: Long,
        val droppedBytes: Long,
    )

    data class Packed<T>(
        val kept: List<T>,
        val droppedPositions: List<Int>,
        val keptBytes: Long,
        val droppedBytes: Long,
    )

    /** Greedily admit every image that fits. A skipped image does not exclude smaller later ones. */
    fun select(sizes: List<Long>, capacity: Long, newestFirst: Boolean = false): Selection {
        val order = if (newestFirst) sizes.indices.reversed().toList() else sizes.indices.toList()
        val packed = pack(order.asSequence(), capacity) { sizes[it] }
        return Selection(packed.kept, packed.droppedPositions.map(order::get), packed.keptBytes, packed.droppedBytes)
    }

    /** Consume lazily so rejected compressed payloads can be released immediately. */
    fun <T> pack(items: Sequence<T>, capacity: Long, sizeOf: (T) -> Long): Packed<T> {
        val kept = ArrayList<T>()
        val dropped = ArrayList<Int>()
        var used = 0L
        var omitted = 0L
        for ((index, item) in items.withIndex()) {
            val size = sizeOf(item)
            require(size >= 0)
            if (capacity >= used && size <= capacity - used) {
                kept.add(item)
                used += size
            } else {
                dropped.add(index)
                omitted += size
            }
        }
        return Packed(kept, dropped, used, omitted)
    }
}
