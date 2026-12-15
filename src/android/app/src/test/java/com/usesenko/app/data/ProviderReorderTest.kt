package com.usesenko.app.data

import com.usesenko.app.data.repository.ProviderConfigOrder
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Reordering providers from a drag in settings, possibly over only part of the list: what the request
 * names leads, everything else follows in its current order. "No change" (null) means the current list.
 */
class ProviderReorderTest {
    private fun reordered(current: List<String>, requested: List<String>): List<String> =
        ProviderConfigOrder.reorder(current, requested) { it } ?: current

    @Test fun reorderTable() {
        val rows = listOf(
            listOf("a", "b", "c") to listOf("c", "a", "b") to listOf("c", "a", "b"),
            listOf("o1", "o2", "a1", "a2") to listOf("o2", "o1") to listOf("o2", "o1", "a1", "a2"),
            listOf("o1", "o2", "a1", "a2", "g1") to listOf("o2", "o1") to listOf("o2", "o1", "a1", "a2", "g1"),
            listOf("a", "b") to listOf("b", "ghost", "a") to listOf("b", "a"),
            listOf("a", "b", "c") to listOf("b", "b", "a") to listOf("b", "a", "c"),
            listOf("a", "b", "c") to emptyList<String>() to listOf("a", "b", "c"),
            listOf("a", "b", "c", "d") to listOf("d", "ghost", "b") to listOf("d", "b", "a", "c"),
        )
        for ((input, expected) in rows) {
            val (current, requested) = input
            val result = reordered(current, requested)
            assertEquals("$current <- $requested", expected, result)
            assertEquals(current.sorted(), result.sorted())
        }
    }
}
