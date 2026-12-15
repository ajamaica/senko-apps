package com.usesenko.app.data

import com.usesenko.app.data.repository.ProviderConfigOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Reordering model groups from a drag in settings: the requested ids lead, unknown and repeated ids are
 * ignored, and groups the request does not mention keep their place after them.
 */
class ModelGroupReorderTest {
    private fun reorder(current: String, requested: String): List<String>? =
        ProviderConfigOrder.reorder(current.split(","), requested.split(",").filter { it.isNotEmpty() }) { it }

    @Test fun reorderTable() {
        val rows = listOf(
            Triple("daily,coding,translate", "coding,daily,translate", "coding,daily,translate"),
            Triple("a,b", "b,ghost,a", "b,a"),
            Triple("a,b,new", "b,a", "b,a,new"),
            Triple("a,b,c", "b,b,a", "b,a,c"),
            Triple("a,b,c,d", "d,ghost,b", "d,b,a,c"),
        )
        for ((current, requested, expected) in rows) {
            assertEquals("$current <- $requested", expected.split(","), reorder(current, requested))
        }
    }

    @Test fun nothingIsLostOrDuplicated() {
        val current = listOf("a", "b", "c", "d")
        val result = ProviderConfigOrder.reorder(current, listOf("d", "ghost", "b")) { it }!!
        assertEquals(current.size, result.size)
        assertEquals(current.sorted(), result.sorted())
    }

    @Test fun anUnchangedOrderNeedsNoSave() {
        assertNull(reorder("a,b,c", "a,b,c"))
    }
}
